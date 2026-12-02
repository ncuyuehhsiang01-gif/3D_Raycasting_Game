TITLE draw.asm - pixel / rectangle / line drawing and color math
; =============================================================================
;  draw.asm  --  共用繪圖工具：畫點、畫矩形、畫線、顏色亮度與混合
; -----------------------------------------------------------------------------
;  負責人：（平台）
;  對應 C++ 原型：PutPixel、FillRect、DrawLine、ShadeI、Mix
;
;  座標都是「像素緩衝區座標」：x = 0 ~ SCREEN_W-1，y = 0 ~ SCREEN_H-1。
;  所有函式都會自動裁切，畫到畫面外不會出錯。
;  顏色格式 00RRGGBBh。顏色運算全部是整數：權重 0~256，乘完右移 8 位元。
; =============================================================================
INCLUDE raycaster.inc

.code

;-----------------------------------------------------------------------------
Draw_Pixel PROC px:SDWORD, py:SDWORD, color:DWORD
; 畫一個點（超出畫面就不畫）
;-----------------------------------------------------------------------------
    mov  eax, px
    cmp  eax, SCREEN_W                  ; 用「無號」比較：負數會變成很大的數，一起排除
    jae  Done
    mov  edx, py
    cmp  edx, SCREEN_H
    jae  Done
    imul edx, edx, SCREEN_W             ; edx = y * SCREEN_W + x
    add  edx, eax
    mov  eax, color
    mov  g_frame[edx * 4], eax
Done:
    ret
Draw_Pixel ENDP

;-----------------------------------------------------------------------------
Draw_FillRect PROC USES ebx esi edi, rx:SDWORD, ry:SDWORD, rw:SDWORD, rh:SDWORD, color:DWORD
; 畫實心矩形：左上角 (rx, ry)，寬 rw、高 rh
;-----------------------------------------------------------------------------
    ; ---- 裁切：ebx = x 起點，esi = x 終點（不含）----
    mov  ebx, rx
    mov  esi, ebx
    add  esi, rw
    cmp  ebx, 0
    jge  X0Ok
    xor  ebx, ebx
X0Ok:
    cmp  esi, SCREEN_W
    jle  X1Ok
    mov  esi, SCREEN_W
X1Ok:
    cmp  ebx, esi
    jge  Done                           ; 寬度 <= 0

    ; ---- 裁切：eax = y 起點，edx = y 終點（不含），之後存回 ry、rh 當迴圈變數 ----
    mov  eax, ry
    mov  edx, eax
    add  edx, rh
    cmp  eax, 0
    jge  Y0Ok
    xor  eax, eax
Y0Ok:
    cmp  edx, SCREEN_H
    jle  Y1Ok
    mov  edx, SCREEN_H
Y1Ok:
    cmp  eax, edx
    jge  Done                           ; 高度 <= 0
    mov  ry, eax                        ; ry = 目前的 y
    mov  rh, edx                        ; rh = y 終點

    sub  esi, ebx                       ; esi = 每列要畫幾個像素
RowLoop:
    mov  eax, ry
    imul eax, eax, SCREEN_W
    add  eax, ebx
    lea  edi, g_frame[eax * 4]          ; edi -> 這一列的起點
    mov  ecx, esi
    mov  eax, color
    rep  stosd                          ; 連續填 ecx 個 DWORD
    inc  ry
    mov  eax, ry
    cmp  eax, rh
    jl   RowLoop
Done:
    ret
Draw_FillRect ENDP

;-----------------------------------------------------------------------------
Draw_Line PROC USES ebx esi edi, x0:SDWORD, y0:SDWORD, x1:SDWORD, y1:SDWORD, color:DWORD
; 畫直線（DDA）：從 (x0, y0) 到 (x1, y1)，每一步的座標 = 起點 + 差值 * i / 步數
;-----------------------------------------------------------------------------
    LOCAL lenX:SDWORD, lenY:SDWORD, steps:SDWORD

    mov  eax, x1
    sub  eax, x0
    mov  lenX, eax
    mov  eax, y1
    sub  eax, y0
    mov  lenY, eax

    ; steps = max(|lenX|, |lenY|)
    mov  eax, lenX
    cdq
    xor  eax, edx
    sub  eax, edx                       ; eax = |lenX|
    mov  ecx, lenY
    mov  edx, ecx
    sar  edx, 31
    xor  ecx, edx
    sub  ecx, edx                       ; ecx = |lenY|
    cmp  eax, ecx
    jge  HaveSteps
    mov  eax, ecx
HaveSteps:
    mov  steps, eax
    test eax, eax
    jnz  StartLoop
    INVOKE Draw_Pixel, x0, y0, color    ; 起點 = 終點：只畫一個點
    ret

StartLoop:
    xor  esi, esi                       ; esi = i
PointLoop:
    mov  eax, lenX                      ; ebx = x0 + lenX * i / steps
    imul eax, esi
    cdq
    idiv steps
    add  eax, x0
    mov  ebx, eax
    mov  eax, lenY                      ; edi = y0 + lenY * i / steps
    imul eax, esi
    cdq
    idiv steps
    add  eax, y0
    mov  edi, eax
    INVOKE Draw_Pixel, ebx, edi, color
    inc  esi
    cmp  esi, steps
    jle  PointLoop
    ret
Draw_Line ENDP

;-----------------------------------------------------------------------------
ColorShade PROC USES ebx, color:DWORD, f:DWORD
; 調整亮度：每個顏色分量 * f / 256（f = 0 全黑，256 原色）
; 回傳：EAX = 新顏色
;-----------------------------------------------------------------------------
    mov  ebx, color

    movzx eax, bl                       ; 藍
    imul eax, f
    shr  eax, 8
    mov  ecx, eax

    movzx eax, bh                       ; 綠
    imul eax, f
    shr  eax, 8
    shl  eax, 8
    or   ecx, eax

    mov  eax, ebx                       ; 紅
    shr  eax, 16
    and  eax, 0FFh
    imul eax, f
    shr  eax, 8
    shl  eax, 16
    or   ecx, eax

    mov  eax, ecx
    ret
ColorShade ENDP

;-----------------------------------------------------------------------------
ColorMix PROC USES ebx esi edi, c1:DWORD, c2:DWORD, w:DWORD
; 混合兩色：每個分量 = (c1 * (256 - w) + c2 * w) / 256
;   w = 0 → 全是 c1；w = 256 → 全是 c2
; 回傳：EAX = 新顏色
;-----------------------------------------------------------------------------
    mov  esi, 256
    sub  esi, w                         ; esi = c1 的權重
    mov  edi, w                         ; edi = c2 的權重
    xor  ebx, ebx                       ; ebx = 結果

    ; 藍（bit 0~7）
    mov  eax, c1
    and  eax, 0FFh
    imul eax, esi
    mov  edx, c2
    and  edx, 0FFh
    imul edx, edi
    add  eax, edx
    shr  eax, 8
    or   ebx, eax

    ; 綠（bit 8~15）
    mov  eax, c1
    shr  eax, 8
    and  eax, 0FFh
    imul eax, esi
    mov  edx, c2
    shr  edx, 8
    and  edx, 0FFh
    imul edx, edi
    add  eax, edx
    shr  eax, 8
    shl  eax, 8
    or   ebx, eax

    ; 紅（bit 16~23）
    mov  eax, c1
    shr  eax, 16
    and  eax, 0FFh
    imul eax, esi
    mov  edx, c2
    shr  edx, 16
    and  edx, 0FFh
    imul edx, edi
    add  eax, edx
    shr  eax, 8
    shl  eax, 16
    or   ebx, eax

    mov  eax, ebx
    ret
ColorMix ENDP

END
