TITLE render.asm - 3D rendering: background and raycasting
; =============================================================================
;  render.asm  --  3D 算圖：天花板 / 地板、Raycasting 畫牆
; -----------------------------------------------------------------------------
;  負責人：（組員 C）
;  對應 C++ 原型（raycaster_v2.cpp）：RenderBackground、RenderWalls
;
;  目前狀態：
;      [完成] RenderBackground（天花板、地板，越靠近地平線越融入霧色）
;      [完成] RenderWalls：CastRay 做 (1)~(6)（DDA 找牆、填 g_hitX/Y）
;                          DrawColumn 做 (7)~(10)（牆高、貼圖、南北向變暗、霧）
;      注意：D 的貼圖完成前，g_tex 是洋紅棋盤格，牆看起來會是洋紅格子（正常）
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
cFogScale   REAL8 28.444444444444443    ; = 256 / FOG_DIST(9.0)，距離乘上它就是霧的權重
                                        ;   （原型是 FOG_DIST 15，覺得霧太淡改成 9；越小霧越濃）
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

texX        SDWORD 0                    ; 貼圖的第幾欄（0 ~ 63）
texY        SDWORD 0                    ; 貼圖的第幾列（0 ~ 63）；也當 FIMUL 的暫存
sideShade   DWORD 0                     ; 牆面亮度 0~256（256 = 原色）
fogW        DWORD 0                     ; 霧的權重 0~FOG_MAX
texStep     REAL8 0.0                   ; 螢幕往下一個像素，貼圖 y 前進多少（= 64 / lineH）
texPos      REAL8 0.0                   ; 目前的貼圖 y（小數）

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
DrawColumn PROC USES ebx esi edi, colX:DWORD
; 第 (7)~(10) 步：依 perpDist 算牆高，以 g_horizon 為中心，貼上貼圖、
;                 南北向牆面調暗、依距離加霧，畫出第 colX 欄
; 輸入：colX；以及 CastRay 填好的 rayDirX/Y、perpDist、side、cell
;       FPU 必須已是截斷模式（RenderWalls 設定）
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

    ; ---- (8) wallX = 撞擊點在那一格牆面上的位置（0 ~ 1）→ 貼圖的第幾欄 ----
    ;      side 0 撞到的是「x = 常數」的牆面，沿著牆走的是 y，所以取 y；side 1 反之
    fld  perpDist
    cmp  side, 0
    jne  WallAlongX
    fmul rayDirY
    fadd g_posY                         ; wallX = posY + perpDist * rayDirY
    jmp  WallFrac
WallAlongX:
    fmul rayDirX
    fadd g_posX                         ; wallX = posX + perpDist * rayDirX
WallFrac:
    fld  st(0)
    frndint                             ; 截斷模式下 = floor（座標都是正的）
    fsubp st(1), st                     ; ST0 = wallX - floor(wallX)，只剩小數
    fmul cTexSize
    fistp texX                          ; 0 ~ 63

    ; 從某些方向看，貼圖會左右相反；翻回來才不會門把一下在左一下在右
    ; （地圖 y 軸朝下，所以條件和 lodev 教學相反）
    cmp  side, 0
    jne  FlipCheckY
    fld  rayDirX
    ftst
    fnstsw ax
    fstp st(0)
    sahf
    jae  FlipDone                       ; side 0 且 rayDirX < 0 才翻
    jmp  DoFlip
FlipCheckY:
    fld  rayDirY
    ftst
    fnstsw ax
    fstp st(0)
    sahf
    jbe  FlipDone                       ; side 1 且 rayDirY > 0 才翻
DoFlip:
    mov  eax, TEX_MASK
    sub  eax, texX
    mov  texX, eax                      ; texX = 63 - texX
FlipDone:

    ; ---- (9) 亮度與霧（整數權重 0~256，給 ColorShade / ColorMix 用）----
    mov  sideShade, 256
    cmp  side, 1
    jne  ShadeDone
    mov  sideShade, 190                 ; 南北向牆面暗一點，轉角才看得出立體感
ShadeDone:
    fld  perpDist
    fmul cFogScale                      ; = perpDist / FOG_DIST * 256
    fistp fogW
    cmp  fogW, FOG_MAX
    jle  FogDone
    mov  fogW, FOG_MAX                  ; 最遠也留一點原色，不會整片變霧
FogDone:

    ; ---- (10) 一個像素一個像素往下畫，貼圖 y 每列前進 texStep ----
    ; texStep = 64 / lineH；texPos 從「裁掉的那一段」之後開始：(y0 - top) * texStep
    fld  cTexSize
    fidiv lineH
    fst  texStep                        ; ST0 仍是 texStep
    mov  eax, drawY0
    sub  eax, wallTop
    mov  texY, eax                      ; 借 texY 當暫存，給 FIMUL 用
    fimul texY
    fstp texPos                         ; FPU 堆疊空

    ; esi -> 這張貼圖的第 texX 欄（第 0 列）
    ;   g_tex[((cell-1) * TEX_PIXELS + texX) * 4]，之後每列再加 texY * TEX_SIZE * 4
    mov  eax, cell
    cmp  eax, 1
    jb   BadCell
    cmp  eax, NUM_TEX
    ja   BadCell
    dec  eax
    imul eax, TEX_PIXELS
    add  eax, texX
    lea  esi, g_tex[eax*4]

    ; edi -> g_frame 第 drawY0 列、第 colX 欄
    mov  edi, drawY0
    imul edi, SCREEN_W
    add  edi, colX
    shl  edi, 2                         ; * 4 bytes
    add  edi, OFFSET g_frame

    mov  ebx, drawY1
    sub  ebx, drawY0                    ; ebx = 要畫幾個像素
    jle  ColDone                        ; 整欄都在畫面外（理論上不會發生）
PixLoop:
    fld  texPos
    fistp texY                          ; (int)texPos
    fld  texPos
    fadd texStep
    fstp texPos
    mov  eax, texY
    and  eax, TEX_MASK                  ; 保險：一定落在 0~63
    shl  eax, TEX_SHIFT + 2             ; * TEX_SIZE * 4 bytes
    mov  eax, [esi + eax]
    cmp  sideShade, 256
    je   NoShade                        ; 256 = 原色，省一次呼叫
    INVOKE ColorShade, eax, sideShade
NoShade:
    INVOKE ColorMix, eax, FOG_COLOR, fogW
    mov  [edi], eax
    add  edi, SCREEN_W * 4              ; 往下一列
    dec  ebx
    jnz  PixLoop
    jmp  ColDone

BadCell:
    ; 不認得的格子：整欄畫洋紅色，一眼就看得出來
    mov  edi, drawY0
    imul edi, SCREEN_W
    add  edi, colX
    shl  edi, 2
    add  edi, OFFSET g_frame
    mov  ecx, drawY1
    sub  ecx, drawY0
    jle  ColDone
BadLoop:
    mov  DWORD PTR [edi], COLOR_MAGENTA
    add  edi, SCREEN_W * 4
    dec  ecx
    jnz  BadLoop
ColDone:
    ret
DrawColumn ENDP

END
