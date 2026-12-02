TITLE textures.asm - procedural textures and lookup tables
; =============================================================================
;  textures.asm  --  啟動時產生所有表格：貼圖、暗角表、晃動表
; -----------------------------------------------------------------------------
;  負責人：（組員 D）
;  對應 C++ 原型（raycaster_v2.cpp）：
;      Hash、Noise、GenBrick、GenStone、GenDoor、GenExit、GenKey、
;      GenVignette、GenBobTable、InitTables
;
;  目前狀態：
;      [完成] Hash（和 C++ 版逐位元相同，可以直接對照結果）
;      [暫時] InitTables：先用「洋紅/黑棋盤格」當所有貼圖、暗角全亮、晃動表填好，
;             讓其他人在真正的貼圖完成前也能測試畫面
;      [待寫] 五張貼圖產生器、GenVignette
;
;  貼圖記憶體配置：
;      第 t 張貼圖（t = 格子種類 - 1）的 (u, v) 像素在
;      g_tex[(t * TEX_PIXELS + v * TEX_SIZE + u) * 4]
;      所以每張貼圖的起點 = OFFSET g_tex + t * TEX_PIXELS * 4
; =============================================================================
INCLUDE raycaster.inc

; 這個檔案自己用的副程式
FillChecker PROTO, pTex:DWORD

; ============================================================================
.data
; 晃動表：sin(2*pi*i/32) * 4 四捨五入（用 Python 算好的，和 C++ 的 GenBobTable 結果相同）
bobInit SDWORD 0, 1, 2, 2, 3, 3, 4, 4, 4, 4, 4, 3, 3, 2, 2, 1
        SDWORD 0, -1, -2, -2, -3, -3, -4, -4, -4, -4, -4, -3, -3, -2, -2, -1

; ============================================================================
.code

;-----------------------------------------------------------------------------
InitTables PROC USES esi edi ebx
; 啟動時呼叫一次
;-----------------------------------------------------------------------------
    ; ---- 貼圖：暫時全部用棋盤格 ----
    ; TODO(D)：換成 GenBrick / GenStone / GenDoor / GenExit / GenKey
    mov  esi, OFFSET g_tex
    mov  ebx, NUM_TEX
TexLoop:
    INVOKE FillChecker, esi
    add  esi, TEX_PIXELS * 4
    dec  ebx
    jnz  TexLoop

    ; ---- 暗角表：暫時全部 256（不變暗）----
    ; TODO(D)：換成 GenVignette（中央 256、四角約 90）
    mov  edi, OFFSET g_vignette
    mov  ecx, SCREEN_PIXELS
    mov  ax, 256
    rep  stosw

    ; ---- 晃動表：從 bobInit 複製 ----
    mov  esi, OFFSET bobInit
    mov  edi, OFFSET g_bobTable
    mov  ecx, BOB_STEPS
    rep  movsd
    ret
InitTables ENDP

;-----------------------------------------------------------------------------
FillChecker PROC USES edi, pTex:DWORD
; 暫時用的測試貼圖：8x8 一格的洋紅 / 深灰棋盤格
;-----------------------------------------------------------------------------
    mov  edi, pTex
    xor  edx, edx                       ; edx = v
VLoop:
    xor  ecx, ecx                       ; ecx = u
ULoop:
    mov  eax, ecx
    xor  eax, edx
    test eax, 8                         ; (u XOR v) 的第 3 位元決定顏色 → 8x8 一格
    jz   Dark
    mov  eax, COLOR_MAGENTA
    jmp  Store
Dark:
    mov  eax, 0303030h
Store:
    mov  [edi], eax
    add  edi, 4
    inc  ecx
    cmp  ecx, TEX_SIZE
    jl   ULoop
    inc  edx
    cmp  edx, TEX_SIZE
    jl   VLoop
    ret
FillChecker ENDP

;-----------------------------------------------------------------------------
Hash PROC hx:SDWORD, hy:SDWORD, hseed:SDWORD
; 整數雜湊：同樣的 (x, y, seed) 永遠得到同樣的「假隨機」數
;   h = x * 374761393 + y * 668265263 + seed * 2246822519
;   h = (h XOR (h >> 13)) * 1274126177
;   h = h XOR (h >> 16)
; 回傳：EAX = h（32 位元無號數）
; 用法（C++ 的 Noise(x, y, seed, amp)）：
;   EAX MOD (2*amp + 1) - amp → 範圍 -amp ~ +amp（記得用無號除法 DIV）
;-----------------------------------------------------------------------------
    mov  eax, hx
    imul eax, eax, 374761393
    mov  edx, hy
    imul edx, edx, 668265263
    add  eax, edx
    mov  edx, hseed
    imul edx, edx, -2048144777          ; = 2246822519（32 位元下相同）
    add  eax, edx

    mov  edx, eax
    shr  edx, 13
    xor  eax, edx
    imul eax, eax, 1274126177

    mov  edx, eax
    shr  edx, 16
    xor  eax, edx
    ret
Hash ENDP

; TODO(D)：以下副程式照 C++ 原型實作，每個都接收貼圖起點位址
;   GenBrick PROC pTex:DWORD    ; 紅磚牆（磚 32x16，奇數排錯開 16）
;   GenStone PROC pTex:DWORD    ; 石牆（石塊 32x32，下緣青苔）
;   GenDoor  PROC pTex:DWORD    ; 木門（4 片木板、2 條鐵條、鉚釘、門把）
;   GenExit  PROC pTex:DWORD    ; 出口（綠色面板、發光邊框、向上箭頭）
;   GenKey   PROC pTex:DWORD    ; 鑰匙方塊（金色、浮雕鑰匙）
;   GenVignette PROC            ; 暗角表（建議用 FPU 算，只在啟動時跑一次）
; 每個顏色分量都要限制在 0~255（C++ 的 Clamp255），建議先寫一個 MakeRGB 副程式。

END
