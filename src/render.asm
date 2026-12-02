TITLE render.asm - 3D rendering: background and raycasting
; =============================================================================
;  render.asm  --  3D 算圖：天花板 / 地板、Raycasting 畫牆
; -----------------------------------------------------------------------------
;  負責人：（組員 C）
;  對應 C++ 原型（raycaster_v2.cpp）：RenderBackground、RenderWalls
;
;  目前狀態：
;      [完成] RenderBackground（天花板、地板，越靠近地平線越融入霧色）
;      [待寫] RenderWalls（專案最核心的部分，下方有逐步說明）
;
;  除錯建議：
;      1. 先只做到第 (7) 步，用單一顏色畫牆，確認形狀正確
;      2. 再加貼圖、陰影、霧
;      3. 數值不對時，在 C++ 原型同一個位置印出 perpDist、lineH 來比對
;         （例如起點、面向東時，第 0、160、319 欄）
; =============================================================================
INCLUDE raycaster.inc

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
RenderWalls PROC USES ebx esi edi
; Raycasting：螢幕每一欄 x 射一條光線，找到牆、算距離、畫出那一欄
;-----------------------------------------------------------------------------
    ; TODO(C)：對照 raycaster_v2.cpp 的 RenderWalls，每一欄 x = 0 ~ SCREEN_W-1：
    ;
    ;  (1) cameraX = 2 * x / SCREEN_W - 1
    ;      rayDirX = dirX + planeX * cameraX，rayDirY 同理
    ;  (2) mapX = (int)posX，mapY = (int)posY
    ;  (3) deltaDistX = |1 / rayDirX|（rayDirX = 0 時用 cHuge），Y 同理
    ;  (4) 依 rayDir 正負決定 stepX = ±1，以及 sideDistX 初始值，Y 同理
    ;  (5) DDA 迴圈：走向 sideDist 比較小的那一軸，直到 g_map[mapY*MAP_W+mapX] != 0
    ;      （跑出地圖就當成 CELL_STONE；記下 side = 0 或 1）
    ;  (6) perpDist = side==0 ? sideDistX - deltaDistX : sideDistY - deltaDistY
    ;      下限 cTiny；並把撞擊點存進 g_hitX[x] / g_hitY[x]（乘 c256 後 fistp）
    ;  (7) lineH = (int)(SCREEN_H / perpDist)，top = g_horizon - lineH/2，裁切到畫面內
    ;  (8) wallX = 撞擊點的小數部分 → texX = (int)(wallX * 64)
    ;      翻轉：side==0 且 rayDirX<0，或 side==1 且 rayDirY>0 → texX = 63 - texX
    ;  (9) sideShade = side==1 ? 190 : 256
    ;      fogW = (int)(perpDist * cFogScale)，上限 FOG_MAX
    ; (10) 每個像素：texY = (int)texPos AND TEX_MASK，texPos += 64 / lineH
    ;      c = g_tex[((cell-1) * TEX_PIXELS + texY * TEX_SIZE + texX) * 4]
    ;      c = ColorShade(c, sideShade)，c = ColorMix(c, FOG_COLOR, fogW)
    ;      寫入 g_frame[(y * SCREEN_W + x) * 4]
    ;
    ;  建議：把 (1)~(6) 和 (7)~(10) 拆成兩個副程式（CastRay、DrawColumn），
    ;        比較好除錯，也比較好寫註解。
    ret
RenderWalls ENDP

END
