TITLE effects.asm - post-processing and minimap
; =============================================================================
;  effects.asm  --  後製效果（暗角、閃光）與小地圖
; -----------------------------------------------------------------------------
;  負責人：（組員 D）
;  對應 C++ 原型（raycaster_v2.cpp）：PostProcess、RenderMinimap
;
;  目前狀態：
;      [完成] PostProcess：套用 g_vignette 暗角與事件閃光
;      [完成] RenderMinimap：地圖格子、玩家位置、面向、每 8 欄視線光線
;      [extra] RenderMinimap：怪物位置（顏色代表巡邏 / 追蹤 / 定身）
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
    LOCAL flashW:SDWORD

    ; flashW = (g_flashFrames > 0 && g_flashTotal > 0) ? 120 * g_flashFrames / g_flashTotal : 0
    xor  eax, eax
    mov  ecx, g_flashFrames
    test ecx, ecx
    jle  FlashReady
    mov  edx, g_flashTotal
    test edx, edx
    jle  FlashReady
    imul eax, ecx, 120
    cdq
    idiv g_flashTotal
FlashReady:
    mov  flashW, eax

    mov  esi, OFFSET g_frame            ; 來源/目的像素緩衝區 (DWORD)
    mov  edi, OFFSET g_vignette         ; 暗角權重表 (WORD)
    mov  ebx, SCREEN_PIXELS             ; 總像素數 (320 * 200)

PixLoop:
    mov  eax, [esi]                     ; eax = 原本的顏色
    cmp  g_fxVignette, 0                ; [extra] 展示開關 3：關閉暗角時跳過，保留原色
    je   VigDone
    movzx edx, WORD PTR [edi]           ; 讀取該像素暗角權重 (0~256)
    INVOKE ColorShade, eax, edx
VigDone:

    mov  edx, flashW
    test edx, edx
    jz   StorePix
    INVOKE ColorMix, eax, g_flashColor, edx

StorePix:
    mov  [esi], eax
    add  esi, 4
    add  edi, 2
    dec  ebx
    jnz  PixLoop
    ret
PostProcess ENDP

;-----------------------------------------------------------------------------
RenderMinimap PROC USES ebx esi edi
; 左上角小地圖：每格 MM_CS x MM_CS 像素，並畫出視線光線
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

    ; ---- 光線（每 8 欄畫一條，顯示當前視野扇形）----
    xor  esi, esi                       ; esi = 畫面欄索引 x (0 ~ SCREEN_W-1)
RayLoop:
    mov  eax, g_hitX[esi * 4]           ; g_hitX 為「格 * 256」
    sar  eax, 6                         ; 乘以 MM_CS(4) 再除以 256 等同 SAR 6
    add  eax, MM_OX
    mov  ex, eax

    mov  eax, g_hitY[esi * 4]
    sar  eax, 6
    add  eax, MM_OY
    mov  ey, eax

    INVOKE Draw_Line, px, py, ex, ey, 0807830h
    add  esi, 8
    cmp  esi, SCREEN_W
    jl   RayLoop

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

    ; ---- [extra] 怪物（3x3 點）：巡邏 = 紫、追蹤 = 橘、定身 = 青 ----
    fld  g_monX
    fmul cMMScale
    fistp ex
    add  ex, MM_OX - 1                  ; 左上角 = 中心 - 1
    fld  g_monY
    fmul cMMScale
    fistp ey
    add  ey, MM_OY - 1
    .IF g_monStun != 0
        mov  ecx, 040E0FFh
    .ELSEIF g_monChasing != 0
        mov  ecx, 0FF8020h
    .ELSE
        mov  ecx, 0B040FFh
    .ENDIF
    INVOKE Draw_FillRect, ex, ey, 3, 3, ecx

    ; ---- 玩家（3x3 紅點）----
    mov  eax, px
    dec  eax
    mov  ecx, py
    dec  ecx
    INVOKE Draw_FillRect, eax, ecx, 3, 3, 0FF3030h
    ret
RenderMinimap ENDP

END