TITLE textures.asm - procedural textures and lookup tables
; =============================================================================
;  textures.asm  --  啟動時產生所有表格：貼圖、暗角表、晃動表
; -----------------------------------------------------------------------------
;  負責人：（組員 D）
;  對應 C++ 原型（raycaster_v2.cpp）：
;      Hash、Noise、MakeRGB、GenBrick、GenStone、GenDoor、GenExit、GenKey、
;      GenVignette、GenBobTable、InitTables
;
;  目前狀態：
;      [完成] Hash、Noise、MakeRGB
;      [完成] GenBrick、GenStone、GenDoor、GenExit、GenKey
;      [完成] GenVignette、InitTables
;
;  貼圖記憶體配置：
;      第 t 張貼圖（t = 格子種類 - 1）的 (u, v) 像素在
;      g_tex[(t * TEX_PIXELS + v * TEX_SIZE + u) * 4]
;      所以每張貼圖的起點 = OFFSET g_tex + t * TEX_PIXELS * 4
; =============================================================================
INCLUDE raycaster.inc

; 這個檔案自己用的副程式
Noise       PROTO, nx:SDWORD, ny:SDWORD, nseed:SDWORD, amp:SDWORD
MakeRGB     PROTO, r:SDWORD, g:SDWORD, b:SDWORD
GenBrick    PROTO, pTex:DWORD
GenStone    PROTO, pTex:DWORD
GenDoor     PROTO, pTex:DWORD
GenExit     PROTO, pTex:DWORD
GenKey      PROTO, pTex:DWORD
GenVignette PROTO
GenMonster  PROTO, pTex:DWORD             ; [extra] 第 6 張：怪物（黑武士）

; ============================================================================
.data
; 晃動表：sin(2*pi*i/32) * 4 四捨五入（和 C++ 的 GenBobTable 結果相同）
bobInit     SDWORD 0, 1, 2, 2, 3, 3, 4, 4, 4, 4, 4, 3, 3, 2, 2, 1
            SDWORD 0, -1, -2, -2, -3, -3, -4, -4, -4, -4, -4, -3, -3, -2, -2, -1

; GenVignette 用的浮點常數
cHalfW      REAL8 160.0                 ; SCREEN_W / 2.0
cHalfH      REAL8 100.0                 ; SCREEN_H / 2.0
cAspectX    REAL8 0.85                  ; 水平方向距離權重
cVigSlope   REAL8 0.5                   ; 暗角衰減係數
cVigMin     REAL8 0.35                  ; 四角最低亮度比例
cOne        REAL8 1.0
cScale256   REAL8 256.0

; --- [extra] 怪物貼圖：像素畫（include/samurai.inc）與它的調色盤 ---
INCLUDE samurai.inc
monPalChars     BYTE ".KkgwrGR"                     ; 像素畫用到的字元
monPalColors    DWORD COLOR_MAGENTA                 ; .  透明
                DWORD 016161Ch                      ; K  黑色盔甲
                DWORD 02A2A34h                      ; k  深灰盔甲板
                DWORD 05C5C6Ch                      ; g  鋼鐵反光
                DWORD 0D0D4E0h                      ; w  刀身
                DWORD 08A1818h                      ; r  紅色綁繩
                DWORD 0D4A838h                      ; G  金色
                DWORD COLOR_EYE                     ; R  紅眼（發光）
MON_PAL_COUNT = 8

; ============================================================================
.code

;-----------------------------------------------------------------------------
InitTables PROC USES esi edi ebx
; 啟動時呼叫一次：產生五張程序化貼圖、暗角表、複製晃動表
;-----------------------------------------------------------------------------
    ; ---- 五張 64x64 貼圖（依 CELL_BRICK=1 ~ CELL_KEY=5 順序）----
    mov  esi, OFFSET g_tex
    INVOKE GenBrick, esi
    add  esi, TEX_PIXELS * 4
    INVOKE GenStone, esi
    add  esi, TEX_PIXELS * 4
    INVOKE GenDoor, esi
    add  esi, TEX_PIXELS * 4
    INVOKE GenExit, esi
    add  esi, TEX_PIXELS * 4
    INVOKE GenKey, esi
    add  esi, TEX_PIXELS * 4
    INVOKE GenMonster, esi              ; [extra] 第 6 張：怪物

    ; ---- 暗角表（中央 256、四角約 90）----
    INVOKE GenVignette

    ; ---- 晃動表：從 bobInit 複製 ----
    mov  esi, OFFSET bobInit
    mov  edi, OFFSET g_bobTable
    mov  ecx, BOB_STEPS
    rep  movsd
    ret
InitTables ENDP

;-----------------------------------------------------------------------------
Hash PROC hx:SDWORD, hy:SDWORD, hseed:SDWORD
; 整數雜湊：同樣的 (x, y, seed) 永遠得到同樣的「假隨機」數
; 回傳：EAX = h（32 位元無號數）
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

;-----------------------------------------------------------------------------
Noise PROC nx:SDWORD, ny:SDWORD, nseed:SDWORD, amp:SDWORD
; 回傳 -amp ~ +amp 之間的偽隨機雜訊（EAX = 結果）
;-----------------------------------------------------------------------------
    INVOKE Hash, nx, ny, nseed
    mov  ecx, amp
    shl  ecx, 1
    inc  ecx                            ; ecx = 2 * amp + 1
    xor  edx, edx                       ; 無號除法前清零 EDX
    div  ecx                            ; edx = Hash(...) % (2 * amp + 1)
    mov  eax, edx
    sub  eax, amp                       ; 範圍平移至 -amp ~ +amp
    ret
Noise ENDP

;-----------------------------------------------------------------------------
MakeRGB PROC r:SDWORD, g:SDWORD, b:SDWORD
; 將 (r, g, b) 各自箝制在 0~255 後組合成 00RRGGBBh（回傳於 EAX）
;-----------------------------------------------------------------------------
    mov  eax, r
    cmp  eax, 0
    jge  R_High
    xor  eax, eax
R_High:
    cmp  eax, 255
    jle  R_Ok
    mov  eax, 255
R_Ok:
    shl  eax, 16
    mov  ecx, eax                       ; ecx 累積最終顏色

    mov  eax, g
    cmp  eax, 0
    jge  G_High
    xor  eax, eax
G_High:
    cmp  eax, 255
    jle  G_Ok
    mov  eax, 255
G_Ok:
    shl  eax, 8
    or   ecx, eax

    mov  eax, b
    cmp  eax, 0
    jge  B_High
    xor  eax, eax
B_High:
    cmp  eax, 255
    jle  B_Ok
    mov  eax, 255
B_Ok:
    or   eax, ecx
    ret
MakeRGB ENDP

;-----------------------------------------------------------------------------
GenBrick PROC USES ebx esi edi, pTex:DWORD
; 貼圖 0：紅磚牆（磚塊 32x16，奇數排錯開半塊，灰色水泥縫與邊緣立體光影）
;-----------------------------------------------------------------------------
    LOCAL row:SDWORD, cellX:SDWORD, cellY:SDWORD, brickId:SDWORD
    LOCAL r:SDWORD, g:SDWORD, b:SDWORD, v:SDWORD, n:SDWORD

    mov  edi, pTex
    xor  esi, esi                       ; esi = y (0~63)
BrickY:
    xor  ebx, ebx                       ; ebx = x (0~63)
BrickX:
    mov  eax, esi
    shr  eax, 4
    mov  row, eax                       ; row = y / 16
    and  eax, 1
    shl  eax, 4                         ; off = (row % 2) * 16
    add  eax, ebx                       ; eax = x + off
    mov  edx, eax
    and  edx, 31
    mov  cellX, edx                     ; cellX = (x + off) % 32
    shr  eax, 5
    mov  brickId, eax                   ; brickId = (x + off) / 32
    mov  eax, esi
    and  eax, 15
    mov  cellY, eax                     ; cellY = y % 16

    cmp  cellY, 2
    jl   IsMortar
    cmp  cellX, 2
    jl   IsMortar

    ; ---- 磚塊本體 ----
    INVOKE Noise, brickId, row, 2, 20
    mov  v, eax                         ; 每塊磚的色偏
    INVOKE Noise, ebx, esi, 3, 14
    mov  n, eax                         ; 像素顆粒雜訊

    ; r = 160 + v + n
    mov  eax, 160
    add  eax, v
    add  eax, n
    mov  r, eax

    ; g = 58 + v / 2 + n
    mov  eax, v
    cdq
    mov  ecx, 2
    idiv ecx
    add  eax, 58
    add  eax, n
    mov  g, eax

    ; b = 42 + v / 3 + n
    mov  eax, v
    cdq
    mov  ecx, 3
    idiv ecx
    add  eax, 42
    add  eax, n
    mov  b, eax

    ; 磚塊邊緣受光與陰影
    cmp  cellY, 2
    jne  BrickChkLeft
    add  r, 30
    add  g, 20
    add  b, 15
BrickChkLeft:
    cmp  cellX, 2
    jne  BrickChkBottom
    add  r, 15
    add  g, 10
    add  b, 8
BrickChkBottom:
    cmp  cellY, 15
    jne  BrickChkRight
    sub  r, 40
    sub  g, 25
    sub  b, 20
BrickChkRight:
    cmp  cellX, 31
    jne  BrickStore
    sub  r, 30
    sub  g, 20
    sub  b, 15
    jmp  BrickStore

IsMortar:
    ; ---- 灰色水泥縫 ----
    INVOKE Noise, ebx, esi, 1, 14
    add  eax, 140
    mov  r, eax
    mov  g, eax
    sub  eax, 8
    mov  b, eax

BrickStore:
    INVOKE MakeRGB, r, g, b
    mov  [edi], eax
    add  edi, 4
    inc  ebx
    cmp  ebx, TEX_SIZE
    jl   BrickX
    inc  esi
    cmp  esi, TEX_SIZE
    jl   BrickY
    ret
GenBrick ENDP

;-----------------------------------------------------------------------------
GenStone PROC USES ebx esi edi, pTex:DWORD
; 貼圖 1：灰石牆（石塊 32x32，錯開 16，石塊下半部有機率長出青苔）
;-----------------------------------------------------------------------------
    LOCAL row:SDWORD, cellX:SDWORD, cellY:SDWORD, stoneId:SDWORD
    LOCAL r:SDWORD, g:SDWORD, b:SDWORD, v:SDWORD, n:SDWORD

    mov  edi, pTex
    xor  esi, esi                       ; esi = y (0~63)
StoneY:
    xor  ebx, ebx                       ; ebx = x (0~63)
StoneX:
    mov  eax, esi
    shr  eax, 5
    mov  row, eax                       ; row = y / 32
    and  eax, 1
    shl  eax, 4                         ; off = (row % 2) * 16
    add  eax, ebx                       ; eax = x + off
    mov  edx, eax
    and  edx, 31
    mov  cellX, edx                     ; cellX = (x + off) % 32
    shr  eax, 5
    mov  stoneId, eax                   ; stoneId = (x + off) / 32
    mov  eax, esi
    and  eax, 31
    mov  cellY, eax                     ; cellY = y % 32

    cmp  cellX, 2
    jl   IsCrevice
    cmp  cellY, 2
    jl   IsCrevice

    ; ---- 石塊本體 ----
    INVOKE Noise, stoneId, row, 5, 16
    mov  v, eax
    INVOKE Noise, ebx, esi, 6, 10
    mov  n, eax

    mov  eax, 100
    add  eax, v
    add  eax, n
    mov  r, eax
    add  eax, 4
    mov  g, eax
    add  eax, 14
    mov  b, eax

    cmp  cellY, 2
    jne  StoneChkLeft
    add  r, 22
    add  g, 22
    add  b, 22
StoneChkLeft:
    cmp  cellX, 2
    jne  StoneChkBottom
    add  r, 12
    add  g, 12
    add  b, 12
StoneChkBottom:
    cmp  cellY, 31
    jne  StoneChkRight
    sub  r, 30
    sub  g, 30
    sub  b, 30
StoneChkRight:
    cmp  cellX, 31
    jne  StoneCheckMoss
    sub  r, 22
    sub  g, 22
    sub  b, 22

StoneCheckMoss:
    ; 青苔：cellY > 22 且 (Hash(x, y, 7) % 100) < (cellY - 22) * 9
    cmp  cellY, 22
    jle  StoneStore
    INVOKE Hash, ebx, esi, 7
    xor  edx, edx
    mov  ecx, 100
    div  ecx                            ; edx = Hash % 100
    mov  eax, cellY
    sub  eax, 22
    imul eax, eax, 9
    cmp  edx, eax
    jge  StoneStore

    INVOKE Noise, ebx, esi, 8, 15
    mov  n, eax
    mov  eax, 55
    add  eax, n
    mov  r, eax
    mov  eax, 100
    add  eax, n
    mov  g, eax
    mov  eax, 48
    add  eax, n
    mov  b, eax
    jmp  StoneStore

IsCrevice:
    ; ---- 石縫 ----
    INVOKE Noise, ebx, esi, 4, 6
    mov  n, eax
    mov  eax, 38
    add  eax, n
    mov  r, eax
    mov  eax, 40
    add  eax, n
    mov  g, eax
    mov  eax, 48
    add  eax, n
    mov  b, eax

StoneStore:
    INVOKE MakeRGB, r, g, b
    mov  [edi], eax
    add  edi, 4
    inc  ebx
    cmp  ebx, TEX_SIZE
    jl   StoneX
    inc  esi
    cmp  esi, TEX_SIZE
    jl   StoneY
    ret
GenStone ENDP

;-----------------------------------------------------------------------------
GenDoor PROC USES ebx esi edi, pTex:DWORD
; 貼圖 2：木門（4 片直木板 + 2 條橫鐵條 + 鉚釘 + 右側金色門把）
;-----------------------------------------------------------------------------
    LOCAL plank:SDWORD, px:SDWORD, pv:SDWORD, grain:SDWORD
    LOCAL r:SDWORD, g:SDWORD, b:SDWORD, n:SDWORD

    mov  edi, pTex
    xor  esi, esi                       ; esi = y (0~63)
DoorY:
    xor  ebx, ebx                       ; ebx = x (0~63)
DoorX:
    mov  eax, ebx
    shr  eax, 4
    mov  plank, eax                     ; plank = x / 16
    mov  eax, ebx
    and  eax, 15
    mov  px, eax                        ; px = x % 16

    cmp  px, 0
    jne  IsWoodPlank
    mov  r, 32                          ; 木板間隙
    mov  g, 20
    mov  b, 10
    jmp  DoorIron

IsWoodPlank:
    INVOKE Noise, plank, 0, 9, 14
    mov  pv, eax                        ; 每片木板色差
    mov  eax, esi
    cdq
    mov  ecx, 6
    idiv ecx                            ; eax = y / 6
    INVOKE Noise, ebx, eax, 10, 10
    mov  grain, eax
    INVOKE Noise, ebx, esi, 11, 5
    add  grain, eax                     ; grain = Noise(x, y/6, 10, 10) + Noise(x, y, 11, 5)

    ; r = 128 + pv + grain
    mov  eax, 128
    add  eax, pv
    add  eax, grain
    mov  r, eax

    ; g = 82 + pv * 2 / 3 + grain
    mov  eax, pv
    shl  eax, 1
    cdq
    mov  ecx, 3
    idiv ecx
    add  eax, 82
    add  eax, grain
    mov  g, eax

    ; b = 46 + pv / 2 + grain / 2
    mov  eax, pv
    cdq
    mov  ecx, 2
    idiv ecx
    mov  b, eax
    mov  eax, grain
    cdq
    idiv ecx
    add  eax, 46
    add  b, eax

    cmp  px, 1
    jne  DoorChkPlankR
    add  r, 18
    add  g, 12
    add  b, 6
DoorChkPlankR:
    cmp  px, 15
    jne  DoorIron
    sub  r, 18
    sub  g, 12
    sub  b, 6

DoorIron:
    ; 鐵條：(y >= 8 && y < 13) || (y >= 51 && y < 56)
    cmp  esi, 8
    jl   DoorKnob
    cmp  esi, 13
    jl   DrawIron
    cmp  esi, 51
    jl   DoorKnob
    cmp  esi, 56
    jge  DoorKnob

DrawIron:
    INVOKE Noise, ebx, esi, 12, 6
    mov  n, eax
    mov  eax, 58
    add  eax, n
    mov  r, eax
    mov  g, eax
    add  eax, 6
    mov  b, eax

    cmp  esi, 8
    je   IronTop
    cmp  esi, 51
    jne  IronChkBot
IronTop:
    add  r, 30
    add  g, 30
    add  b, 30
IronChkBot:
    cmp  esi, 12
    je   IronBot
    cmp  esi, 55
    jne  IronChkRivet
IronBot:
    sub  r, 20
    sub  g, 20
    sub  b, 20
IronChkRivet:
    cmp  px, 8
    jne  DoorKnob
    cmp  esi, 10
    je   DrawRivet
    cmp  esi, 53
    jne  DoorKnob
DrawRivet:
    mov  r, 175
    mov  g, 175
    mov  b, 185

DoorKnob:
    ; 金色門把：x in [47, 52], y in [28, 36]
    cmp  ebx, 47
    jl   DoorStore
    cmp  ebx, 52
    jg   DoorStore
    cmp  esi, 28
    jl   DoorStore
    cmp  esi, 36
    jg   DoorStore

    mov  r, 225
    mov  g, 172
    mov  b, 40
    cmp  ebx, 47
    je   KnobHi
    cmp  esi, 28
    jne  KnobChkLo
KnobHi:
    mov  r, 255
    mov  g, 225
    mov  b, 110
KnobChkLo:
    cmp  ebx, 52
    je   KnobLo
    cmp  esi, 36
    jne  DoorStore
KnobLo:
    mov  r, 150
    mov  g, 105
    mov  b, 15

DoorStore:
    INVOKE MakeRGB, r, g, b
    mov  [edi], eax
    add  edi, 4
    inc  ebx
    cmp  ebx, TEX_SIZE
    jl   DoorX
    inc  esi
    cmp  esi, TEX_SIZE
    jl   DoorY
    ret
GenDoor ENDP

;-----------------------------------------------------------------------------
GenExit PROC USES ebx esi edi, pTex:DWORD
; 貼圖 3：出口（深綠掃描線面板 + 發光邊框光暈 + 向上箭頭）
;-----------------------------------------------------------------------------
    LOCAL edgeDist:SDWORD, r:SDWORD, g:SDWORD, b:SDWORD, dxAbs:SDWORD

    mov  edi, pTex
    xor  esi, esi                       ; esi = y (0~63)
ExitY:
    xor  ebx, ebx                       ; ebx = x (0~63)
ExitX:
    ; e = min(x, y, 63 - x, 63 - y)
    mov  eax, ebx
    cmp  esi, eax
    jge  E1
    mov  eax, esi
E1:
    mov  edx, TEX_MASK
    sub  edx, ebx
    cmp  edx, eax
    jge  E2
    mov  eax, edx
E2:
    mov  edx, TEX_MASK
    sub  edx, esi
    cmp  edx, eax
    jge  E3
    mov  eax, edx
E3:
    mov  edgeDist, eax

    INVOKE Noise, ebx, esi, 13, 6
    mov  edx, eax
    add  eax, 12
    mov  r, eax
    mov  eax, 42
    add  eax, edx
    mov  g, eax
    mov  eax, 28
    add  eax, edx
    mov  b, eax

    ; 掃描線 (y % 4 == 0)
    test esi, 3
    jnz  ExitBorder
    add  g, 14
    add  b, 8

ExitBorder:
    cmp  edgeDist, 3
    jge  ExitGlow
    mov  r, 70
    mov  g, 255
    mov  b, 160
    jmp  ExitArrow

ExitGlow:
    cmp  edgeDist, 7
    jge  ExitArrow
    mov  ecx, 7
    sub  ecx, edgeDist                  ; ecx = 7 - e
    mov  eax, ecx
    shl  eax, 3
    add  eax, 30
    mov  r, eax                         ; 30 + (7 - e) * 8
    mov  eax, ecx
    imul eax, eax, 25
    add  eax, 120
    mov  g, eax                         ; 120 + (7 - e) * 25
    mov  eax, ecx
    imul eax, eax, 15
    add  eax, 70
    mov  b, eax                         ; 70 + (7 - e) * 15

ExitArrow:
    ; dxAbs = abs(x - 32)
    mov  eax, ebx
    sub  eax, 32
    cdq
    xor  eax, edx
    sub  eax, edx
    mov  dxAbs, eax

    ; 箭頭三角形：y in [16, 33] 且 dx <= y - 16
    cmp  esi, 16
    jl   ExitStore
    cmp  esi, 34
    jge  ExitShaft
    mov  eax, esi
    sub  eax, 16
    cmp  dxAbs, eax
    jle  DrawArrow
    jmp  ExitStore

ExitShaft:
    ; 箭身：y in [34, 47] 且 dx <= 5
    cmp  esi, 48
    jge  ExitStore
    cmp  dxAbs, 5
    jg   ExitStore

DrawArrow:
    mov  r, 140
    mov  g, 255
    mov  b, 195

ExitStore:
    INVOKE MakeRGB, r, g, b
    mov  [edi], eax
    add  edi, 4
    inc  ebx
    cmp  ebx, TEX_SIZE
    jl   ExitX
    inc  esi
    cmp  esi, TEX_SIZE
    jl   ExitY
    ret
GenExit ENDP

;-----------------------------------------------------------------------------
GenKey PROC USES ebx esi edi, pTex:DWORD
; 貼圖 4：金色鑰匙方塊（立體邊框 + 浮雕鑰匙圖案）
;-----------------------------------------------------------------------------
    LOCAL r:SDWORD, g:SDWORD, b:SDWORD

    mov  edi, pTex
    xor  esi, esi                       ; esi = y (0~63)
KeyY:
    xor  ebx, ebx                       ; ebx = x (0~63)
KeyX:
    INVOKE Noise, ebx, esi, 14, 10
    mov  ecx, eax
    add  eax, 205
    mov  r, eax
    mov  eax, 158
    add  eax, ecx
    mov  g, eax
    mov  eax, ecx
    cdq
    mov  ecx, 2
    idiv ecx
    add  eax, 25
    mov  b, eax

    ; 左上受光 / 右下陰影
    cmp  ebx, 3
    jl   KeyHi
    cmp  esi, 3
    jge  KeyChkLo
KeyHi:
    mov  r, 255
    mov  g, 215
    mov  b, 80
KeyChkLo:
    cmp  ebx, TEX_MASK - 3
    jg   KeyLo
    cmp  esi, TEX_MASK - 3
    jle  KeyEmblem
KeyLo:
    mov  r, 135
    mov  g, 95
    mov  b, 10

KeyEmblem:
    ; 1. 圓環：(x-20)^2 + (y-32)^2 in [36, 110]
    mov  eax, ebx
    sub  eax, 20
    imul eax, eax
    mov  edx, esi
    sub  edx, 32
    imul edx, edx
    add  eax, edx
    cmp  eax, 36
    jl   KeyStem
    cmp  eax, 110
    jle  DrawKeyIcon

KeyStem:
    ; 2. 鑰匙桿：x in [29, 55], y in [30, 34]
    cmp  ebx, 29
    jl   KeyStore
    cmp  ebx, 55
    jg   KeyStore
    cmp  esi, 30
    jl   KeyTooth1
    cmp  esi, 34
    jle  DrawKeyIcon

KeyTooth1:
    ; 3. 齒一：x in [44, 47], y in [35, 40]
    cmp  ebx, 44
    jl   KeyStore
    cmp  ebx, 47
    jg   KeyTooth2
    cmp  esi, 35
    jl   KeyStore
    cmp  esi, 40
    jle  DrawKeyIcon

KeyTooth2:
    ; 4. 齒二：x in [51, 54], y in [35, 43]
    cmp  ebx, 51
    jl   KeyStore
    cmp  ebx, 54
    jg   KeyStore
    cmp  esi, 35
    jl   KeyStore
    cmp  esi, 43
    jg   KeyStore

DrawKeyIcon:
    mov  r, 115
    mov  g, 78
    mov  b, 5

KeyStore:
    INVOKE MakeRGB, r, g, b
    mov  [edi], eax
    add  edi, 4
    inc  ebx
    cmp  ebx, TEX_SIZE
    jl   KeyX
    inc  esi
    cmp  esi, TEX_SIZE
    jl   KeyY
    ret
GenKey ENDP

;-----------------------------------------------------------------------------
GenVignette PROC USES ebx esi edi
; 暗角表：中央亮度 256，四角約 90（存成 WORD 陣列 g_vignette）
;-----------------------------------------------------------------------------
    LOCAL deltaCoord:SDWORD, vigVal:SDWORD, dySq:REAL8

    mov  edi, OFFSET g_vignette
    xor  esi, esi                       ; esi = y (0 ~ SCREEN_H-1)
VigY:
    ; dy = (y - 100) / 100.0; dySq = dy * dy
    mov  eax, esi
    sub  eax, SCREEN_H / 2
    mov  deltaCoord, eax
    fild deltaCoord
    fdiv cHalfH
    fmul st(0), st(0)
    fstp dySq                           ; FPU 堆疊已清空

    xor  ebx, ebx                       ; ebx = x (0 ~ SCREEN_W-1)
VigX:
    ; dx = (x - 160) / 160.0; d2 = dx*dx * 0.85 + dySq
    mov  eax, ebx
    sub  eax, SCREEN_W / 2
    mov  deltaCoord, eax
    fild deltaCoord
    fdiv cHalfW
    fmul st(0), st(0)
    fmul cAspectX
    fadd dySq                           ; st(0) = d2

    ; b = 1.0 - 0.5 * d2
    fmul cVigSlope
    fld  cOne
    fsubrp st(1), st(0)                 ; st(0) = 1.0 - 0.5 * d2

    ; if (b < 0.35) b = 0.35
    fcomp cVigMin
    fnstsw ax
    sahf
    jae  VigScale
    fld  cVigMin
    jmp  VigStore

VigScale:
    ; 重新載入剛才比較時彈出的 b
    mov  eax, ebx
    sub  eax, SCREEN_W / 2
    mov  deltaCoord, eax
    fild deltaCoord
    fdiv cHalfW
    fmul st(0), st(0)
    fmul cAspectX
    fadd dySq
    fmul cVigSlope
    fld  cOne
    fsubrp st(1), st(0)

VigStore:
    fmul cScale256
    fistp vigVal                        ; FPU 堆疊已清空
    mov  ax, WORD PTR vigVal
    mov  [edi], ax
    add  edi, 2

    inc  ebx
    cmp  ebx, SCREEN_W
    jl   VigX
    inc  esi
    cmp  esi, SCREEN_H
    jl   VigY
    ret
GenVignette ENDP

;-----------------------------------------------------------------------------
GenMonster PROC USES ebx esi edi, pTex:DWORD
; [extra] 怪物貼圖：把 samuraiArt 的每個字元查調色盤，轉成 00RRGGBBh 顏色
; 不在調色盤裡的字元當成透明（COLOR_MAGENTA）
;-----------------------------------------------------------------------------
    mov  edi, pTex
    mov  esi, OFFSET samuraiArt
    mov  ecx, TEX_PIXELS
MonPixel:
    mov  al, [esi]                      ; 這個像素的字元
    xor  ebx, ebx
MonFindPal:
    cmp  al, monPalChars[ebx]
    je   MonFound
    inc  ebx
    cmp  ebx, MON_PAL_COUNT
    jb   MonFindPal
    mov  edx, COLOR_MAGENTA             ; 找不到：透明
    jmp  MonStore
MonFound:
    mov  edx, monPalColors[ebx * 4]
MonStore:
    mov  [edi], edx
    add  edi, 4
    inc  esi
    dec  ecx
    jnz  MonPixel
    ret
GenMonster ENDP

END