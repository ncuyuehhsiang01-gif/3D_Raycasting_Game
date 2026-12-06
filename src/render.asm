TITLE render.asm - 3D rendering: background and raycasting
; =============================================================================
;  render.asm  --  3D 算圖：天花板 / 地板、Raycasting 畫牆
; -----------------------------------------------------------------------------
;  負責人：（組員 C）
;  對應 C++ 原型（raycaster_v2.cpp）：RenderBackground、RenderWalls
;
;  目前狀態：
;      [完成] RenderBackground（天花板、地板，越靠近地平線越融入霧色）
;      [完成] RenderWalls 第 (1)~(7) 步：CastRay（DDA 找牆、填 g_hitX/Y）
;             + DrawColumn（目前用「格子種類對應的單色」畫牆形）
;      [待寫] 第 (8)~(10) 步：貼圖、南北向牆面變暗、霧（改 DrawColumn）
;
;  浮點轉整數：RenderWalls 開頭把 FPU 捨入模式設成「向零截斷」（= C++ 的 (int)），
;              結束前改回原本的設定，所以 CastRay / DrawColumn 裡的 FISTP 都是截斷。
;
;  除錯建議：
;      1. 先只做到第 (7) 步，用單一顏色畫牆，確認形狀正確
;      2. 再加貼圖、陰影、霧
;      3. 數值不對時，在 C++ 原型同一個位置印出 perpDist、lineH 來比對
;         （例如起點、面向東時，第 0、160、319 欄）
; =============================================================================
INCLUDE raycaster.inc

; 這個檔案自己用的副程式
CastRay     PROTO, colX:DWORD
DrawColumn  PROTO, colX:DWORD

; ============================================================================
.data
; --- RenderWalls 會用到的浮點常數 ---
cOne        REAL8 1.0
cTwo        REAL8 2.0
cScreenW    REAL8 320.0                 ; = SCREEN_W
cScreenH    REAL8 200.0                 ; = SCREEN_H
cTexSize    REAL8 64.0                  ; = TEX_SIZE
cFogScale   REAL8 17.066666666666666    ; = 256 / FOG_DIST(15.0)，距離乘上它就是霧的權重
cHuge       REAL8 1.0e30                ; 光線與某軸平行時的 deltaDist
cTiny       REAL8 1.0e-4                ; perpDist 的下限，避免除以 0
c256        REAL8 256.0                 ; 存 g_hitX / g_hitY 時用（格 x 256）

; --- CastRay 算出來、DrawColumn 要用的「這一欄」的光線資料 ---
;     （一次只處理一欄，所以放在模組變數就好，不必每欄重新配置）
rayDirX     REAL8 0.0                   ; 光線方向
rayDirY     REAL8 0.0
deltaDistX  REAL8 0.0                   ; 光線在 x 方向走過一整格要多長
deltaDistY  REAL8 0.0
sideDistX   REAL8 0.0                   ; 從起點到下一條垂直格線的距離
sideDistY   REAL8 0.0
perpDist    REAL8 0.0                   ; 到牆的垂直距離（沒有魚眼）
mapX        SDWORD 0                    ; 光線目前所在的格子
mapY        SDWORD 0
stepX       SDWORD 0                    ; 每次往 x 走 +1 或 -1 格
stepY       SDWORD 0
side        DWORD 0                     ; 0 = 撞到東西向的牆面（跨 x 格線），1 = 跨 y 格線
cell        DWORD 0                     ; 撞到的格子種類（1 ~ CELL_MAX）
lineH       SDWORD 0                    ; 這一欄牆的高度（像素）
wallTop     SDWORD 0                    ; 牆頂 y（沒裁切，可能 < 0，第 (10) 步算貼圖要用）
drawY0      SDWORD 0                    ; 實際要畫的範圍 [drawY0, drawY1)
drawY1      SDWORD 0

; --- 第 (7) 步暫時用的單色：依格子種類（0 ~ CELL_MAX）選顏色，00RRGGBBh ---
;     加上第 (8)~(10) 步的貼圖後就不用了
wallColors  DWORD COLOR_MAGENTA         ; 0 空地：不應該撞到
            DWORD 0B04030h              ; 1 紅磚
            DWORD 0808080h              ; 2 石牆
            DWORD 08B5A2Bh              ; 3 門
            DWORD 030C060h              ; 4 出口
            DWORD 0FFD040h              ; 5 鑰匙

; ============================================================================
.code

;-----------------------------------------------------------------------------
RenderBackground PROC USES ebx esi edi
; 天花板與地板：靠近地平線（遠處）融入霧色，靠近畫面上下緣（近處）是原色
; 每一列顏色相同，算一次就用 REP STOSD 填滿整列
;-----------------------------------------------------------------------------
    mov  edi, OFFSET g_frame            ; edi -> 目前要填的列（STOSD 會自動往後移）
    xor  ebx, ebx                       ; ebx = y
RowLoop:
    mov  eax, g_horizon
    cmp  ebx, eax
    jge  IsFloor

    ; 天花板：dist = horizon - y，span = horizon
    mov  esi, CEIL_COLOR
    mov  ecx, eax                       ; ecx = span
    sub  eax, ebx                       ; eax = dist
    jmp  CalcWeight
IsFloor:
    ; 地板：dist = y - horizon，span = SCREEN_H - horizon
    mov  esi, FLOOR_COLOR
    mov  ecx, SCREEN_H
    sub  ecx, eax                       ; ecx = span
    mov  eax, ebx
    sub  eax, g_horizon                 ; eax = dist

CalcWeight:
    ; w = 256 - dist * 256 / span，限制在 0 ~ 256
    cmp  ecx, 1
    jge  SpanOk
    mov  ecx, 1
SpanOk:
    shl  eax, 8
    cdq
    idiv ecx
    mov  edx, 256
    sub  edx, eax
    cmp  edx, 0
    jge  WNotNeg
    xor  edx, edx
WNotNeg:
    cmp  edx, 256
    jle  WOk
    mov  edx, 256
WOk:
    INVOKE ColorMix, esi, FOG_COLOR, edx

    mov  ecx, SCREEN_W                  ; 整列填同一個顏色
    rep  stosd

    inc  ebx
    cmp  ebx, SCREEN_H
    jl   RowLoop
    ret
RenderBackground ENDP

;-----------------------------------------------------------------------------
RenderWalls PROC USES ebx
; Raycasting：螢幕每一欄 x 射一條光線，找到牆、算距離、畫出那一欄
; 每欄：CastRay 做 (1)~(6)，DrawColumn 做 (7)~(10)
;-----------------------------------------------------------------------------
    LOCAL savedCW:WORD, truncCW:WORD

    ; FISTP 預設四捨五入；C++ 的 (int) 是向零截斷，所以整段先切成截斷模式
    fnstcw savedCW
    mov  ax, savedCW
    or   ax, 0C00h                      ; RC = 11b：向零截斷
    mov  truncCW, ax
    fldcw truncCW

    xor  ebx, ebx                       ; ebx = x
ColLoop:
    INVOKE CastRay, ebx
    INVOKE DrawColumn, ebx
    inc  ebx
    cmp  ebx, SCREEN_W
    jl   ColLoop

    fldcw savedCW                       ; 還原，別影響其他模組的 FISTP
    ret
RenderWalls ENDP

;-----------------------------------------------------------------------------
CastRay PROC, colX:DWORD
; 第 (1)~(6) 步：螢幕第 colX 欄的光線，用 DDA 找到第一面牆
; 輸入：colX = 欄（0 ~ SCREEN_W-1）；FPU 必須已是截斷模式（RenderWalls 設定）
; 輸出（模組變數）：rayDirX/Y、side、cell、perpDist；並填 g_hitX/Y[colX]
;-----------------------------------------------------------------------------
    ; ---- (1) cameraX = 2*x/W - 1（-1 = 最左，+1 = 最右），rayDir = dir + plane*cameraX ----
    fild colX
    fmul cTwo
    fdiv cScreenW
    fsub cOne                           ; ST0 = cameraX
    fld  st(0)                          ; 複製一份，X、Y 各用一次
    fmul g_planeX
    fadd g_dirX
    fstp rayDirX                        ; ST0 = cameraX
    fmul g_planeY
    fadd g_dirY
    fstp rayDirY                        ; FPU 堆疊空

    ; ---- (2) 起點所在的格子（截斷 = floor，因為座標都是正的） ----
    fld  g_posX
    fistp mapX
    fld  g_posY
    fistp mapY

    ; ---- (3) deltaDist = |1 / rayDir|：光線跨過一整格時走的長度 ----
    fld  rayDirX
    ftst
    fnstsw ax
    fstp st(0)                          ; FSTP 不改 AX，先彈掉再判斷
    sahf
    jne  DxNonZero
    fld  cHuge                          ; 與 y 軸平行：永遠不會跨 x 格線
    jmp  DxStore
DxNonZero:
    fld  cOne
    fdiv rayDirX
    fabs
DxStore:
    fstp deltaDistX

    fld  rayDirY
    ftst
    fnstsw ax
    fstp st(0)
    sahf
    jne  DyNonZero
    fld  cHuge
    jmp  DyStore
DyNonZero:
    fld  cOne
    fdiv rayDirY
    fabs
DyStore:
    fstp deltaDistY

    ; ---- (4) 步進方向，以及起點到第一條格線的距離 ----
    fld  rayDirX
    ftst
    fnstsw ax
    fstp st(0)
    sahf
    jae  XPositive                      ; rayDirX >= 0（和 C++ 一樣，0 算正向）
    mov  stepX, -1
    fld  g_posX                         ; sideDistX = (posX - mapX) * deltaDistX
    fisub mapX
    fmul deltaDistX
    fstp sideDistX
    jmp  XDone
XPositive:
    mov  stepX, 1
    fild mapX                           ; sideDistX = (mapX + 1 - posX) * deltaDistX
    fadd cOne
    fsub g_posX
    fmul deltaDistX
    fstp sideDistX
XDone:

    fld  rayDirY
    ftst
    fnstsw ax
    fstp st(0)
    sahf
    jae  YPositive
    mov  stepY, -1
    fld  g_posY
    fisub mapY
    fmul deltaDistY
    fstp sideDistY
    jmp  YDone
YPositive:
    mov  stepY, 1
    fild mapY
    fadd cOne
    fsub g_posY
    fmul deltaDistY
    fstp sideDistY
YDone:

    ; ---- (5) DDA：每次往「比較近的那條格線」跨一格，直到撞到非空格 ----
DdaLoop:
    fld  sideDistX
    fcomp sideDistY
    fnstsw ax
    sahf
    jae  StepAlongY                     ; sideDistX >= sideDistY → 走 y
    fld  sideDistX
    fadd deltaDistX
    fstp sideDistX
    mov  eax, stepX
    add  mapX, eax
    mov  side, 0
    jmp  CheckCell
StepAlongY:
    fld  sideDistY
    fadd deltaDistY
    fstp sideDistY
    mov  eax, stepY
    add  mapY, eax
    mov  side, 1

CheckCell:
    mov  eax, mapX
    cmp  eax, 0
    jl   OutOfMap
    cmp  eax, MAP_W
    jge  OutOfMap
    mov  ecx, mapY
    cmp  ecx, 0
    jl   OutOfMap
    cmp  ecx, MAP_H
    jge  OutOfMap
    imul ecx, MAP_W                     ; g_map[mapY * MAP_W + mapX]
    add  ecx, eax
    movzx eax, g_map[ecx]
    cmp  eax, CELL_EMPTY
    je   DdaLoop
    mov  cell, eax
    jmp  HitFound
OutOfMap:
    mov  cell, CELL_STONE               ; 跑出地圖：當成石牆，保證迴圈會結束
HitFound:

    ; ---- (6) 垂直距離 = 最後一次跨格「之前」的 sideDist（不是光線長度，所以沒有魚眼） ----
    cmp  side, 0
    jne  PerpFromY
    fld  sideDistX
    fsub deltaDistX
    jmp  PerpClamp
PerpFromY:
    fld  sideDistY
    fsub deltaDistY
PerpClamp:
    fcom cTiny
    fnstsw ax
    sahf
    jae  PerpOk
    fstp st(0)                          ; 太近（貼著牆）：用下限，避免除以 0
    fld  cTiny
PerpOk:
    fstp perpDist

    ; 撞擊點 = pos + perpDist * rayDir，存成「格 x 256」給小地圖畫光線
    mov  ecx, colX
    fld  perpDist
    fmul rayDirX
    fadd g_posX
    fmul c256
    fistp g_hitX[ecx*4]
    fld  perpDist
    fmul rayDirY
    fadd g_posY
    fmul c256
    fistp g_hitY[ecx*4]
    ret
CastRay ENDP

;-----------------------------------------------------------------------------
DrawColumn PROC USES edi, colX:DWORD
; 第 (7) 步：依 perpDist 算牆高，以 g_horizon 為中心畫出第 colX 欄
; 目前用單色（wallColors[cell]），跨 y 格線的牆面調暗，方便確認牆形和 side 是否正確
; TODO(C) 第 (8)~(10) 步：改成貼圖、sideShade、霧
; 輸入：colX；以及 CastRay 填好的 perpDist、side、cell
;-----------------------------------------------------------------------------
    ; ---- (7) lineH = (int)(SCREEN_H / perpDist)，至少 1 ----
    fld  cScreenH
    fdiv perpDist
    fistp lineH                         ; perpDist >= 1e-4，最大 2,000,000，放得進 32 位元
    cmp  lineH, 1
    jge  LineHOk
    mov  lineH, 1
LineHOk:

    ; top = horizon - lineH/2，bottom = top + lineH
    mov  eax, lineH
    sar  eax, 1                         ; lineH > 0，所以 SAR = C++ 的 /2
    mov  edx, g_horizon
    sub  edx, eax
    mov  wallTop, edx                   ; 第 (10) 步算 texPos 起點要用沒裁切的 top
    add  edx, lineH                     ; edx = bottom

    ; 裁切到 [0, SCREEN_H)
    mov  eax, wallTop
    cmp  eax, 0
    jge  Y0Ok
    xor  eax, eax
Y0Ok:
    mov  drawY0, eax
    cmp  edx, SCREEN_H
    jle  Y1Ok
    mov  edx, SCREEN_H
Y1Ok:
    mov  drawY1, edx

    ; ---- 暫時的單色：依格子種類查表，不認得的格子用洋紅色 ----
    mov  eax, cell
    cmp  eax, CELL_MAX
    jbe  CellOk
    xor  eax, eax                       ; wallColors[0] = 洋紅
CellOk:
    mov  eax, wallColors[eax*4]
    cmp  side, 1
    jne  ColorReady
    INVOKE ColorShade, eax, 190         ; 和之後 sideShade 的值一樣
ColorReady:

    ; ---- 由上往下填這一欄；每往下一列，位址 + SCREEN_W*4 ----
    mov  ecx, drawY1
    sub  ecx, drawY0                    ; ecx = 要畫幾個像素
    jle  ColDone                        ; 整欄都在畫面外（理論上不會發生）
    mov  edi, drawY0
    imul edi, SCREEN_W
    add  edi, colX
    shl  edi, 2                         ; * 4 bytes
    add  edi, OFFSET g_frame
PixLoop:
    mov  [edi], eax
    add  edi, SCREEN_W * 4
    dec  ecx
    jnz  PixLoop
ColDone:
    ret
DrawColumn ENDP

END
