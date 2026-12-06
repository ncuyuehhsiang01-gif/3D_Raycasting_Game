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
;  Raycasting 原理（每一幀）：
;      螢幕有 SCREEN_W 欄，每一欄從玩家位置朝某個方向射出一條光線。
;      光線在地圖格子間一格一格前進（DDA），撞到第一面牆就停下，
;      依「到牆的距離」決定這一欄牆要畫多高：越遠越矮，所以看起來有深度。
;      副程式分工：
;          RenderWalls  每一欄呼叫下面兩個，並設定 FPU 捨入模式
;          CastRay      (1)~(6) 算光線方向、DDA 找牆、算距離
;          DrawColumn   (7)~(10) 算牆高、貼圖座標、亮度與霧，畫出這一欄
;
;  浮點運算小抄（x87 FPU，這個檔案用到的）：
;      fild n          ; 整數 n 推入 FPU（ST0 = n）
;      fistp n         ; ST0 轉成整數存到 n 並彈出（這裡是向零截斷，見下面）
;      fisub n         ; ST0 = ST0 - 整數 n
;      fidiv n         ; ST0 = ST0 / 整數 n
;      fimul n         ; ST0 = ST0 * 整數 n
;      fabs            ; ST0 = |ST0|
;      frndint         ; ST0 取整數（依捨入模式；截斷模式下對正數 = floor）
;      fstp st(0)      ; 直接丟掉 ST0（用完的值要彈掉，堆疊才會是空的）
;      判斷正負：fld a / ftst / fnstsw ax / fstp st(0) / sahf，之後用 jb（< 0）、
;                ja（> 0）、je（= 0）；FSTP 不會改 AX，所以可以先彈掉再判斷
;      比大小：  fld a / fcomp b / fnstsw ax / sahf，之後用 ja / jb / jae / jbe
;
;  浮點轉整數：RenderWalls 開頭把 FPU 捨入模式設成「向零截斷」（= C++ 的 (int)），
;              結束前改回原本的設定，所以 CastRay / DrawColumn 裡的 FISTP 都是截斷。
;              （寫法和 game.asm 的 TryMove 相同）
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
; 參數：無（讀 g_posX/Y、g_dirX/Y、g_planeX/Y、g_map、g_horizon、g_tex）
; 回傳：無（畫進 g_frame，並填好 g_hitX / g_hitY 給小地圖用）
; 呼叫時機：每幀在 RenderBackground 之後，牆才會蓋在天花板 / 地板上面
;-----------------------------------------------------------------------------
    LOCAL savedCW:WORD, truncCW:WORD

    ; ---- 切換 FPU 捨入模式 ----
    ; FISTP 預設四捨五入；C++ 的 (int) 是向零截斷，所以整段先切成截斷模式
    ; 控制字的 bit 10~11（RC）：00 = 四捨五入，11 = 向零截斷
    fnstcw savedCW                      ; 先記下原本的設定，最後要還原
    mov  ax, savedCW
    or   ax, 0C00h                      ; RC = 11b：向零截斷
    mov  truncCW, ax
    fldcw truncCW

    ; ---- 由左到右，每一欄射一條光線、畫一欄牆 ----
    xor  ebx, ebx                       ; ebx = x（用 EBX 是因為 INVOKE 會弄亂 EAX/ECX/EDX）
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
; 參數：colX = 欄（0 ~ SCREEN_W-1）
; 回傳：無；結果放在模組變數 rayDirX/Y、side、cell、perpDist，
;       並填 g_hitX[colX]、g_hitY[colX]
; 前提：FPU 必須已是截斷模式（RenderWalls 設定）
; 對應 C++：RenderWalls 迴圈內 (1)~(6) 段
;-----------------------------------------------------------------------------
    ; ---- (1) cameraX = 2*x/W - 1（-1 = 最左，+1 = 最右），rayDir = dir + plane*cameraX ----
    ;      dir 是正前方，plane 是往右的相機平面；欄越靠右，光線越往 plane 方向偏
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
    ;      例：rayDirX = 0.5 → x 每前進 1 格，光線要走 2 單位長
    fld  rayDirX
    ftst                                ; 和 0 比較，結果在 FPU 狀態字
    fnstsw ax
    fstp st(0)                          ; FSTP 不改 AX，先彈掉再判斷
    sahf
    jne  DxNonZero
    fld  cHuge                          ; 與 y 軸平行：永遠不會跨 x 格線
    jmp  DxStore
DxNonZero:
    fld  cOne
    fdiv rayDirX
    fabs                                ; 距離一定是正的，方向交給 stepX
DxStore:
    fstp deltaDistX

    ; deltaDistY：同上，換成 y
    fld  rayDirY
    ftst
    fnstsw ax
    fstp st(0)
    sahf
    jne  DyNonZero
    fld  cHuge                          ; 與 x 軸平行：永遠不會跨 y 格線
    jmp  DyStore
DyNonZero:
    fld  cOne
    fdiv rayDirY
    fabs
DyStore:
    fstp deltaDistY

    ; ---- (4) 步進方向，以及起點到第一條格線的距離 ----
    ;      玩家不一定站在格子正中央，所以第一段不是整格：
    ;      往負方向 → 到本格左（上）緣的距離 = pos - map
    ;      往正方向 → 到本格右（下）緣的距離 = map + 1 - pos
    ;      再乘上 deltaDist，換算成光線要走的長度
    fld  rayDirX
    ftst
    fnstsw ax
    fstp st(0)
    sahf
    jae  XPositive                      ; rayDirX >= 0（和 C++ 一樣，0 算正向）
    mov  stepX, -1                      ; 光線往左（-x）
    fld  g_posX                         ; sideDistX = (posX - mapX) * deltaDistX
    fisub mapX
    fmul deltaDistX
    fstp sideDistX
    jmp  XDone
XPositive:
    mov  stepX, 1                       ; 光線往右（+x）
    fild mapX                          ; sideDistX = (mapX + 1 - posX) * deltaDistX
    fadd cOne
    fsub g_posX
    fmul deltaDistX
    fstp sideDistX
XDone:

    ; y 方向：同上（地圖 y 軸朝下，-y 是往上 / 北）
    fld  rayDirY
    ftst
    fnstsw ax
    fstp st(0)
    sahf
    jae  YPositive
    mov  stepY, -1                      ; 光線往上（-y，北）
    fld  g_posY                         ; sideDistY = (posY - mapY) * deltaDistY
    fisub mapY
    fmul deltaDistY
    fstp sideDistY
    jmp  YDone
YPositive:
    mov  stepY, 1                       ; 光線往下（+y，南）
    fild mapY                           ; sideDistY = (mapY + 1 - posY) * deltaDistY
    fadd cOne
    fsub g_posY
    fmul deltaDistY
    fstp sideDistY
YDone:

    ; ---- (5) DDA：每次往「比較近的那條格線」跨一格，直到撞到非空格 ----
    ;      sideDistX / Y 是「光線走到下一條 x / y 格線要多長」，
    ;      哪個比較小就代表先碰到哪條格線，就往那個方向跨一格。
    ;      這樣光線經過的每一格都會檢查到，不會穿牆。
DdaLoop:
    fld  sideDistX
    fcomp sideDistY                     ; 比較後彈出，堆疊又是空的
    fnstsw ax
    sahf
    jae  StepAlongY                     ; sideDistX >= sideDistY → 走 y
    ; 先碰到 x 格線：往左 / 右跨一格
    fld  sideDistX
    fadd deltaDistX                     ; 下一條 x 格線又遠了一整格
    fstp sideDistX
    mov  eax, stepX
    add  mapX, eax
    mov  side, 0                        ; 撞到的會是「x = 常數」的牆面（東西兩面）
    jmp  CheckCell
StepAlongY:
    ; 先碰到 y 格線：往上 / 下跨一格
    fld  sideDistY
    fadd deltaDistY
    fstp sideDistY
    mov  eax, stepY
    add  mapY, eax
    mov  side, 1                        ; 撞到的會是「y = 常數」的牆面（南北兩面）

CheckCell:
    ; 先檢查有沒有跑出地圖，再讀 g_map（不檢查會讀到地圖外的記憶體）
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
    movzx eax, g_map[ecx]               ; g_map 是 BYTE，擴展成 32 位元
    cmp  eax, CELL_EMPTY
    je   DdaLoop                        ; 空地：繼續往前走
    mov  cell, eax                      ; 撞到牆 / 門 / 出口 / 鑰匙，記下種類選貼圖
    jmp  HitFound
OutOfMap:
    mov  cell, CELL_STONE               ; 跑出地圖：當成石牆，保證迴圈會結束
HitFound:

    ; ---- (6) 垂直距離 = 最後一次跨格「之前」的 sideDist（不是光線長度，所以沒有魚眼） ----
    ;      迴圈最後一次已經多加了一個 deltaDist，要減回來才是撞到牆面時的距離。
    ;      這個距離是「沿著 dir 方向」量的，所以面對平的牆時每一欄都一樣遠，
    ;      牆的上下緣才會是直線；如果用光線實際長度，畫面兩側會往外彎（魚眼）。
    cmp  side, 0
    jne  PerpFromY
    fld  sideDistX
    fsub deltaDistX
    jmp  PerpClamp
PerpFromY:
    fld  sideDistY
    fsub deltaDistY
PerpClamp:
    fcom cTiny                          ; FCOM 不彈出：ST0 留著，下面還要存
    fnstsw ax
    sahf
    jae  PerpOk
    fstp st(0)                          ; 太近（貼著牆）：用下限，避免除以 0
    fld  cTiny
PerpOk:
    fstp perpDist

    ; 撞擊點 = pos + perpDist * rayDir，存成「格 x 256」給小地圖畫光線
    ; （effects.asm 的 RenderMinimap 會讀；用整數存是因為小地圖只需要像素精度）
    mov  ecx, colX                      ; ecx = 陣列索引，每個元素 4 bytes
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
; 參數：colX = 欄（0 ~ SCREEN_W-1）；另外讀 CastRay 填好的
;       rayDirX/Y、perpDist、side、cell
; 回傳：無（畫進 g_frame 的第 colX 欄）
; 前提：FPU 必須已是截斷模式（RenderWalls 設定）
; 對應 C++：RenderWalls 迴圈內 (7)~(10) 段
; 暫存器（第 (10) 步畫像素時）：
;       ebx = 還剩幾個像素要畫，esi -> 貼圖這一欄的頂端，edi -> g_frame 目前像素
;       （都是要保留的暫存器，所以呼叫 ColorShade / ColorMix 後還在）
;-----------------------------------------------------------------------------
    ; ---- (7) lineH = (int)(SCREEN_H / perpDist)，至少 1 ----
    ;      距離 1 格時牆剛好等於畫面高；2 格時一半高……（透視：高度和距離成反比）
    fld  cScreenH
    fdiv perpDist
    fistp lineH                         ; perpDist >= 1e-4，最大 2,000,000，放得進 32 位元
    cmp  lineH, 1
    jge  LineHOk
    mov  lineH, 1
LineHOk:

    ; top = horizon - lineH/2，bottom = top + lineH
    ; 以 g_horizon（不是固定的畫面中線）為中心，走路晃動時牆才會跟著上下動
    mov  eax, lineH
    sar  eax, 1                         ; lineH > 0，所以 SAR = C++ 的 /2
    mov  edx, g_horizon
    sub  edx, eax
    mov  wallTop, edx                   ; 第 (10) 步算 texPos 起點要用沒裁切的 top
    add  edx, lineH                     ; edx = bottom

    ; 裁切到 [0, SCREEN_H)：靠近牆時 lineH 會比畫面還高，超出的部分不能寫進 g_frame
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
    ;      例：撞擊點 y = 3.25 → 打在這格牆面 1/4 的位置 → 貼圖第 16 欄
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
    fld  st(0)                          ; ST0 = ST1 = wallX
    frndint                            ; 截斷模式下 = floor（座標都是正的）
    fsubp st(1), st                     ; ST0 = wallX - floor(wallX)，只剩小數
    fmul cTexSize
    fistp texX                          ; 0 ~ 63（小數 < 1，所以乘 64 後最多 63.99）

    ; 從某些方向看，貼圖會左右相反；翻回來才不會門把一下在左一下在右
    ; 例：同一面牆從東邊看和從西邊看，wallX 增加的方向在畫面上剛好相反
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
    ; side 1：看 rayDirY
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
    ;      這兩個值整欄都一樣，在畫像素之前先算好，迴圈裡就不用再算浮點數
    mov  sideShade, 256
    cmp  side, 1
    jne  ShadeDone
    mov  sideShade, 190                 ; 南北向牆面暗一點，轉角才看得出立體感
ShadeDone:
    fld  perpDist
    fmul cFogScale                      ; = perpDist / FOG_DIST * 256（乘法比除法快）
    fistp fogW                          ; 越遠權重越大，越接近 FOG_COLOR
    cmp  fogW, FOG_MAX
    jle  FogDone
    mov  fogW, FOG_MAX                  ; 最遠也留一點原色，不會整片變霧
FogDone:

    ; ---- (10) 一個像素一個像素往下畫，貼圖 y 每列前進 texStep ----
    ; texStep = 64 / lineH：整面牆 lineH 個像素要對應到貼圖的 64 列
    ;   （牆比 64 高時 texStep < 1，同一列貼圖會重複畫好幾個像素 → 放大）
    ; texPos 從「裁掉的那一段」之後開始：(y0 - top) * texStep
    ;   （貼近牆時上面被裁掉，如果從 0 開始，貼圖會被壓扁、對不上）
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
    jb   BadCell                        ; 0（空地）沒有貼圖
    cmp  eax, NUM_TEX
    ja   BadCell                        ; 超過貼圖張數：地圖資料有問題
    dec  eax                            ; 第 (cell - 1) 張貼圖
    imul eax, TEX_PIXELS
    add  eax, texX
    lea  esi, g_tex[eax*4]              ; LEA 只算位址，不讀記憶體

    ; edi -> g_frame 第 drawY0 列、第 colX 欄：(y * SCREEN_W + x) * 4
    mov  edi, drawY0
    imul edi, SCREEN_W
    add  edi, colX
    shl  edi, 2                         ; * 4 bytes
    add  edi, OFFSET g_frame

    mov  ebx, drawY1
    sub  ebx, drawY0                    ; ebx = 要畫幾個像素
    jle  ColDone                        ; 整欄都在畫面外（理論上不會發生）
PixLoop:
    ; 貼圖 y = (int)texPos，然後 texPos 往下走一步
    fld  texPos
    fistp texY                          ; (int)texPos（截斷模式）
    fld  texPos
    fadd texStep
    fstp texPos
    mov  eax, texY
    and  eax, TEX_MASK                  ; 保險：一定落在 0~63，不會讀出貼圖範圍
    shl  eax, TEX_SHIFT + 2             ; * TEX_SIZE * 4 bytes（往下 texY 列）
    mov  eax, [esi + eax]               ; eax = 貼圖顏色 00RRGGBBh

    ; 先調亮度，再混霧（順序和 C++ 原型一樣）
    cmp  sideShade, 256
    je   NoShade                        ; 256 = 原色，省一次呼叫
    INVOKE ColorShade, eax, sideShade
NoShade:
    INVOKE ColorMix, eax, FOG_COLOR, fogW
    mov  [edi], eax                     ; 寫進畫面
    add  edi, SCREEN_W * 4              ; 往下一列
    dec  ebx
    jnz  PixLoop
    jmp  ColDone

BadCell:
    ; 不認得的格子：整欄畫洋紅色，一眼就看得出來（見 TASKS.md「測試方式」）
    mov  edi, drawY0                    ; edi -> g_frame 第 drawY0 列、第 colX 欄
    imul edi, SCREEN_W
    add  edi, colX
    shl  edi, 2
    add  edi, OFFSET g_frame
    mov  ecx, drawY1
    sub  ecx, drawY0                    ; ecx = 要畫幾個像素（這裡沒有 INVOKE，用 ECX 就好）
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
