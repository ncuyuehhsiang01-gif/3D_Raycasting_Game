TITLE effects.asm - post-processing and minimap
; =============================================================================
;  effects.asm  --  後製效果（暗角、閃光）與小地圖
; -----------------------------------------------------------------------------
;  負責人：（組員 D）
;  對應 C++ 原型（raycaster_v2.cpp）：PostProcess、RenderMinimap
;
;  目前狀態：
;      [完成] RenderMinimap：地圖格子、玩家位置、面向
;      [待寫] RenderMinimap 的光線（要等 RenderWalls 填好 g_hitX / g_hitY）
;      [待寫] PostProcess
;
;  主迴圈順序是 PostProcess → RenderMinimap，所以小地圖不會被暗角弄暗。
; =============================================================================
INCLUDE raycaster.inc

; ============================================================================
.data
; 小地圖每種格子的顏色（用格子種類當索引）
mmColors    DWORD 01C1C24h              ; CELL_EMPTY
            DWORD 0A84030h              ; CELL_BRICK
            DWORD 06E7284h              ; CELL_STONE
            DWORD 08A5A2Eh              ; CELL_DOOR
            DWORD 040FF90h              ; CELL_EXIT
            DWORD 0FFD040h              ; CELL_KEY

cMMScale    REAL8 4.0                   ; = MM_CS（每格幾像素）
cDirLen     REAL8 6.0                   ; 面向線長度（像素）

; ============================================================================
.code

;-----------------------------------------------------------------------------
PostProcess PROC USES ebx esi edi
; 對整個畫面做：暗角（乘上 g_vignette）＋ 閃光（混入 g_flashColor）
;-----------------------------------------------------------------------------
    ; TODO(D)：對照 C++ 的 PostProcess
    ;   flashW = g_flashFrames > 0 ? 120 * g_flashFrames / g_flashTotal : 0
    ;   每個像素 i = 0 ~ SCREEN_PIXELS-1：
    ;     c = ColorShade(g_frame[i], g_vignette[i])     ← g_vignette 是 WORD 陣列
    ;     若 flashW != 0：c = ColorMix(c, g_flashColor, flashW)
    ;     g_frame[i] = c
    ;   提示：esi 指向 g_frame、edi 指向 g_vignette，每次各自前進 4 和 2 bytes
    ret
PostProcess ENDP

;-----------------------------------------------------------------------------
RenderMinimap PROC USES ebx esi edi
; 左上角小地圖：每格 MM_CS x MM_CS 像素
;-----------------------------------------------------------------------------
    LOCAL px:SDWORD, py:SDWORD, ex:SDWORD, ey:SDWORD

    ; ---- 黑色外框 ----
    INVOKE Draw_FillRect, MM_OX - 1, MM_OY - 1, MAP_W * MM_CS + 2, MAP_H * MM_CS + 2, 0

    ; ---- 每一格 ----
    xor  esi, esi                       ; esi = 格 y
CellRow:
    xor  edi, edi                       ; edi = 格 x
CellCol:
    mov  eax, esi                       ; 讀 g_map[y * MAP_W + x]
    imul eax, eax, MAP_W
    add  eax, edi
    movzx eax, g_map[eax]
    cmp  eax, CELL_MAX
    jbe  ColorOk
    mov  ebx, COLOR_MAGENTA             ; 不認得的格子 → 洋紅色
    jmp  DrawCell
ColorOk:
    mov  ebx, mmColors[eax * 4]
DrawCell:
    mov  eax, edi                       ; 螢幕 x = MM_OX + x * MM_CS
    imul eax, eax, MM_CS
    add  eax, MM_OX
    mov  ecx, esi                       ; 螢幕 y = MM_OY + y * MM_CS
    imul ecx, ecx, MM_CS
    add  ecx, MM_OY
    INVOKE Draw_FillRect, eax, ecx, MM_CS, MM_CS, ebx
    inc  edi
    cmp  edi, MAP_W
    jl   CellCol
    inc  esi
    cmp  esi, MAP_H
    jl   CellRow

    ; ---- 玩家在小地圖上的位置 ----
    fld  g_posX
    fmul cMMScale
    fistp px
    add  px, MM_OX
    fld  g_posY
    fmul cMMScale
    fistp py
    add  py, MM_OY

    ; ---- 光線 ----
    ; TODO(D)：等 RenderWalls 完成後，每 8 欄畫一條：
    ;   終點 = MM_OX + g_hitX[x] * MM_CS / 256（g_hitX 是「格 x 256」，所以 SAR 6 即可）
    ;   INVOKE Draw_Line, px, py, 終點x, 終點y, 0807830h

    ; ---- 面向（白線）----
    fld  g_dirX
    fmul cDirLen
    fistp ex
    mov  eax, px
    add  ex, eax
    fld  g_dirY
    fmul cDirLen
    fistp ey
    mov  eax, py
    add  ey, eax
    INVOKE Draw_Line, px, py, ex, ey, 0FFFFFFh

    ; ---- 玩家（3x3 紅點）----
    mov  eax, px
    dec  eax
    mov  ecx, py
    dec  ecx
    INVOKE Draw_FillRect, eax, ecx, 3, 3, 0FF3030h
    ret
RenderMinimap ENDP

END
