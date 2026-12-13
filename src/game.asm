TITLE game.asm - game logic: init, input, movement, interaction
; =============================================================================
;  game.asm  --  遊戲邏輯
; -----------------------------------------------------------------------------
;  負責人：（組員 B）
;  對應 C++ 原型（raycaster_v2.cpp）：
;      InitGame、SetMessage、Flash、IsWalkable、Interact、TryMove、Rotate、UpdateGame
;
;  目前狀態：
;      [完成] InitGame、SetMessage、FlashScreen、IsWalkable、TryMove、Rotate、Interact
;      [完成] UpdateGame：前後移動、左右轉向、閃光倒數與走路晃動
;
;  浮點運算小抄（x87 FPU）：
;      fld  a          ; 推入 a           ST0 = a
;      fadd b          ; ST0 = ST0 + b
;      fmul b          ; ST0 = ST0 * b
;      fstp a          ; 存回 a 並彈出（記得每個 fld 都要有對應的彈出）
;      fistp n         ; ST0 轉成整數存到 n（四捨五入）並彈出
;      比較：fld a / fcomp b / fnstsw ax / sahf，之後用 ja / jb / je 判斷
;            （MASM 6.11 不支援 FCOMI，只能用這個寫法）
;      小數轉整數要向零截斷（C++ 的 (int)）：見 TryMove 的捨入模式設定
; =============================================================================
INCLUDE raycaster.inc

; 這個檔案自己用的副程式
; IsWalkable 的 PROTO 已移到 raycaster.inc（[extra] 怪物也要用）
Interact    PROTO, cellX:SDWORD, cellY:SDWORD
MoveAlongView PROTO, direction:SDWORD
TryMove     PROTO
Rotate      PROTO, dirSign:SDWORD
RotateVector PROTO, pX:PTR REAL8, pY:PTR REAL8, pSin:PTR REAL8
CollapsePassages PROTO                  ; [extra] 拿到鑰匙時封路

; ============================================================================
.data
; --- 常數（和 C++ 原型相同）---
cStartPos   REAL8 1.5                   ; 起點 (1.5, 1.5)
cFovPlane   REAL8 0.66                  ; 相機平面長度
cMoveSpeed  REAL8 0.06                  ; 每幀移動距離（格）
cRadius     REAL8 0.2                   ; 玩家碰撞半徑
cRotCos     REAL8 0.9989876708478425    ; cos(0.045)，每幀轉 0.045 弧度
cRotSin     REAL8 0.044984814037660234  ; sin(0.045)

; --- TryMove 的輸入：這一步要移動多少（呼叫前先填好）---
moveDX      REAL8 0.0
moveDY      REAL8 0.0

; --- 畫面訊息 ---
szMsgStart  BYTE "Find the KEY and ESCAPE. Beware the SAMURAI!", 0    ; [extra] 提醒有怪物
szMsgKey    BYTE "Got the KEY! The tunnels collapsed behind you...", 0  ; [extra] 通道塌陷
szMsgOpen   BYTE "The door is open!", 0
szMsgLocked BYTE "The door is locked. You need a key.", 0

; --- 閃光（顏色格式 00RRGGBBh、持續幀數）---
FLASH_KEY_COLOR  = 0FFD040h             ; 撿鑰匙：金光
FLASH_KEY_FRAMES = 24
FLASH_DOOR_COLOR = 0FFFFFFh             ; 開門：白光
FLASH_DOOR_FRAMES = 14
FLASH_WIN_COLOR  = 040FF90h             ; 過關：綠光
FLASH_WIN_FRAMES = 40

; ============================================================================
.code

;-----------------------------------------------------------------------------
InitGame PROC USES esi edi
; 載入關卡、把玩家放回起點、重設所有狀態。遊戲開始時和按 R 時呼叫。
;-----------------------------------------------------------------------------
    ; ---- 關卡字元 '0'~'5' 轉成數字 0~5，複製到 g_map ----
    mov  esi, OFFSET g_level
    mov  edi, OFFSET g_map
    mov  ecx, MAP_W * MAP_H
CopyLoop:
    mov  al, [esi]
    sub  al, '0'
    mov  [edi], al
    inc  esi
    inc  edi
    loop CopyLoop

    ; ---- 玩家：站在 (1.5, 1.5)，面向東 dir = (1, 0)，plane = (0, 0.66) ----
    ;      地圖 y 軸朝下，所以面向 +x 時右手邊是 +y
    fld  cStartPos
    fstp g_posX
    fld  cStartPos
    fstp g_posY
    fld1
    fstp g_dirX
    fldz
    fstp g_dirY
    fldz
    fstp g_planeX
    fld  cFovPlane
    fstp g_planeY

    ; ---- 狀態 ----
    mov  g_hasKey, 0
    mov  g_won, 0
    mov  g_bobIndex, 0
    mov  g_flashFrames, 0
    mov  g_horizon, SCREEN_H / 2
    INVOKE GetTickCount
    mov  g_startTick, eax
    mov  g_endTick, 0
    INVOKE SetMessage, OFFSET szMsgStart
    INVOKE Monster_Init                 ; [extra] 怪物回到出生點，清除定身、閃光燈冷卻、無敵
    ret
InitGame ENDP

;-----------------------------------------------------------------------------
SetMessage PROC pText:DWORD
; 在畫面上方顯示一則訊息，約 MSG_SHOW_MS 毫秒後自動消失
;-----------------------------------------------------------------------------
    mov  eax, pText
    mov  g_msgPtr, eax
    INVOKE GetTickCount
    mov  g_msgTick, eax
    ret
SetMessage ENDP

;-----------------------------------------------------------------------------
FlashScreen PROC color:DWORD, frames:DWORD
; 觸發畫面閃光：PostProcess 會依剩餘幀數把畫面混入 color，逐幀淡出
;-----------------------------------------------------------------------------
    mov  eax, color
    mov  g_flashColor, eax
    mov  eax, frames
    mov  g_flashFrames, eax
    mov  g_flashTotal, eax
    ret
FlashScreen ENDP

;-----------------------------------------------------------------------------
UpdateGame PROC
; 每幀呼叫一次
;-----------------------------------------------------------------------------
    LOCAL oldX:REAL8, oldY:REAL8

    ; ---- (1) 閃光倒數（過關後也要繼續淡出）----
    .IF g_flashFrames != 0
        dec  g_flashFrames
    .ENDIF

    ; ---- (2) 玩家操作（還沒過關才處理）----
    .IF g_won == 0
        fld  g_posX
        fstp oldX
        fld  g_posY
        fstp oldY

        INVOKE IsKeyDown, 'W'
        .IF eax == 0
            INVOKE IsKeyDown, VK_UP
        .ENDIF
        .IF eax != 0
            INVOKE MoveAlongView, 1
            cmp  g_won, 0               ; 前進碰到出口後，略過這一幀剩餘的操作
            jne  SettleBob
        .ENDIF

        INVOKE IsKeyDown, 'S'
        .IF eax == 0
            INVOKE IsKeyDown, VK_DOWN
        .ENDIF
        .IF eax != 0
            INVOKE MoveAlongView, -1
            cmp  g_won, 0
            jne  SettleBob
        .ENDIF

        INVOKE IsKeyDown, 'A'
        .IF eax == 0
            INVOKE IsKeyDown, VK_LEFT
        .ENDIF
        .IF eax != 0
            INVOKE Rotate, -1
        .ENDIF

        INVOKE IsKeyDown, 'D'
        .IF eax == 0
            INVOKE IsKeyDown, VK_RIGHT
        .ENDIF
        .IF eax != 0
            INVOKE Rotate, 1
        .ENDIF

        ; 碰撞、原地轉向和抵銷的移動按鍵都可能讓座標維持原值。
        fld  g_posX
        fcomp oldX
        fnstsw ax
        sahf
        jne  AdvanceBob
        fld  g_posY
        fcomp oldY
        fnstsw ax
        sahf
        jne  AdvanceBob
    .ENDIF

SettleBob:
    ; 停步或過關後，繼續走到目前半週期的終點（索引 0 或 16）。
    test g_bobIndex, (BOB_STEPS / 2) - 1
    jz   UpdateHorizon
AdvanceBob:
    mov  eax, g_bobIndex
    inc  eax
    and  eax, BOB_STEPS - 1
    mov  g_bobIndex, eax

    ; ---- (3) 地平線 = 畫面中線 + 晃動量 ----
UpdateHorizon:
    mov  eax, g_bobIndex
    mov  eax, g_bobTable[eax * 4]
    add  eax, SCREEN_H / 2
    mov  g_horizon, eax
    ret
UpdateGame ENDP

;-----------------------------------------------------------------------------
IsWalkable PROC cellX:SDWORD, cellY:SDWORD
; 某格能不能走進去？
; 參數：cellX、cellY 是從 0 開始的地圖格座標
; 回傳：EAX = 1 可以（在地圖內且是 CELL_EMPTY）；0 不行
;-----------------------------------------------------------------------------
    ; 以無號數比較，負座標也會被判定為超出尺寸。
    mov  ecx, cellX
    cmp  ecx, MAP_W
    jae  WalkBlocked
    mov  edx, cellY
    cmp  edx, MAP_H
    jae  WalkBlocked

    imul edx, edx, MAP_W
    add  edx, ecx                       ; edx = cellY * MAP_W + cellX
    xor  eax, eax
    cmp  g_map[edx], CELL_EMPTY
    sete al
    ret

WalkBlocked:
    xor  eax, eax
    ret
IsWalkable ENDP

;-----------------------------------------------------------------------------
Interact PROC cellX:SDWORD, cellY:SDWORD
; 玩家碰到不可通行的格子時，依格子種類更新關卡狀態。
;-----------------------------------------------------------------------------
    mov  ecx, cellX
    cmp  ecx, MAP_W
    jae  InteractDone
    mov  edx, cellY
    cmp  edx, MAP_H
    jae  InteractDone

    imul edx, edx, MAP_W
    add  edx, ecx
    mov  al, g_map[edx]
    .IF al == CELL_KEY
        mov  g_map[edx], CELL_EMPTY
        mov  g_hasKey, 1
        INVOKE SetMessage, OFFSET szMsgKey
        INVOKE FlashScreen, FLASH_KEY_COLOR, FLASH_KEY_FRAMES
        INVOKE Sound_Play, SND_KEY      ; [extra] 音效
        INVOKE CollapsePassages         ; [extra] 通道塌陷：封住左右兩條回頭路
    .ELSEIF al == CELL_DOOR
        .IF g_hasKey != 0
            mov  g_map[edx], CELL_EMPTY
            INVOKE SetMessage, OFFSET szMsgOpen
            INVOKE FlashScreen, FLASH_DOOR_COLOR, FLASH_DOOR_FRAMES
            INVOKE Sound_Play, SND_DOOR ; [extra] 音效
        .ELSE
            INVOKE SetMessage, OFFSET szMsgLocked
        .ENDIF
    .ELSEIF al == CELL_EXIT
        .IF g_won == 0
            INVOKE GetTickCount
            mov  g_endTick, eax
            mov  g_won, 1
            INVOKE FlashScreen, FLASH_WIN_COLOR, FLASH_WIN_FRAMES
            INVOKE Record_Submit        ; [extra] 比較並儲存最佳紀錄（g_endTick 已設定好）
            INVOKE Sound_Play, SND_WIN  ; [extra] 音效
        .ENDIF
    .ENDIF
InteractDone:
    ret
Interact ENDP

;-----------------------------------------------------------------------------
MoveAlongView PROC direction:SDWORD
; direction = 1 時前進，-1 時後退。依面向計算位移後嘗試移動。
;-----------------------------------------------------------------------------
    fild direction
    fmul cMoveSpeed
    fld  st(0)
    fmul g_dirX
    fstp moveDX
    fmul g_dirY
    fstp moveDY
    INVOKE TryMove
    ret
MoveAlongView ENDP

;-----------------------------------------------------------------------------
TryMove PROC
; 依 moveDX、moveDY 移動玩家；x、y 分開檢查碰撞（可以貼著牆滑行）
;-----------------------------------------------------------------------------
    LOCAL nextPos:REAL8, probePos:REAL8, cellX:SDWORD, cellY:SDWORD
    LOCAL savedCW:WORD, truncateCW:WORD

    fnstcw savedCW
    mov  ax, savedCW
    or   ax, 0C00h                      ; RC 位元都設為 1，讓 FISTP 向零截斷
    mov  truncateCW, ax

    fld  moveDX
    ftst
    fnstsw ax
    sahf
    je   SkipX
    fadd g_posX
    fstp nextPos
    fld  cRadius
    ja   ProbeX
    fchs                                ; 向左移動時檢查玩家左緣
ProbeX:
    fadd nextPos
    fstp probePos                       ; 比照原型，先把探測座標存為雙精度
    fldcw truncateCW
    fld  probePos
    fistp cellX
    fld  g_posY
    fistp cellY
    fldcw savedCW
    INVOKE IsWalkable, cellX, cellY
    .IF eax != 0
        fld  nextPos
        fstp g_posX
    .ELSE
        INVOKE Interact, cellX, cellY
        .IF g_won != 0                  ; X 方向碰到出口時，當幀立即停止移動
            ret
        .ENDIF
    .ENDIF
    jmp  MoveY
SkipX:
    fstp st(0)

MoveY:
    fld  moveDY
    ftst
    fnstsw ax
    sahf
    je   SkipY
    fadd g_posY
    fstp nextPos
    fld  cRadius
    ja   ProbeY
    fchs                                ; 向上移動時檢查玩家上緣
ProbeY:
    fadd nextPos
    fstp probePos
    fldcw truncateCW
    fld  g_posX                         ; Y 碰撞使用 X 階段更新後的位置
    fistp cellX
    fld  probePos
    fistp cellY
    fldcw savedCW
    INVOKE IsWalkable, cellX, cellY
    .IF eax != 0
        fld  nextPos
        fstp g_posY
    .ELSE
        INVOKE Interact, cellX, cellY
    .ENDIF
    ret
SkipY:
    fstp st(0)
    ret
TryMove ENDP

;-----------------------------------------------------------------------------
Rotate PROC dirSign:SDWORD
; 轉向：dirSign = 1 右轉，-1 左轉。同時旋轉 dir 和 plane 兩個向量。
;   x' = x * cos - y * sin
;   y' = x * sin + y * cos      （左轉時 sin 用負值）
;-----------------------------------------------------------------------------
    LOCAL signedSin:REAL8

    fild dirSign
    fmul cRotSin
    fstp signedSin
    INVOKE RotateVector, ADDR g_dirX, ADDR g_dirY, ADDR signedSin
    INVOKE RotateVector, ADDR g_planeX, ADDR g_planeY, ADDR signedSin
    ret
Rotate ENDP

;-----------------------------------------------------------------------------
RotateVector PROC pX:PTR REAL8, pY:PTR REAL8, pSin:PTR REAL8
; 就地旋轉向量。先算完兩個新分量，再覆寫原本的 X、Y。
;-----------------------------------------------------------------------------
    mov  eax, pX
    mov  ecx, pY
    mov  edx, pSin

    fld  REAL8 PTR [eax]
    fmul REAL8 PTR [edx]
    fld  REAL8 PTR [ecx]
    fmul cRotCos
    faddp st(1), st(0)                  ; y' = x * sin + y * cos

    fld  REAL8 PTR [eax]
    fmul cRotCos
    fld  REAL8 PTR [ecx]
    fmul REAL8 PTR [edx]
    fsubp st(1), st(0)                  ; x' = x * cos - y * sin

    fstp REAL8 PTR [eax]
    fstp REAL8 PTR [ecx]
    ret
RotateVector ENDP

;-----------------------------------------------------------------------------
CollapsePassages PROC USES ebx
; [extra] 拿到鑰匙時，把 g_sealCells（level.asm）列出的格子改成石牆。
; 封路格的選擇已用 BFS 驗證過：封住後從鑰匙還是走得到木門和出口。
; 怪物剛好站在某一格時那一格不封（否則怪物會卡在牆裡）；少封一格只會多一條路。
; 玩家撿鑰匙時一定在鑰匙旁邊，離封路格至少 3 格，不會被封在牆裡。
;-----------------------------------------------------------------------------
    LOCAL monCX:SDWORD, monCY:SDWORD

    INVOKE PointCell, OFFSET g_monX, OFFSET g_monY
    mov  monCX, eax
    mov  monCY, edx

    xor  ebx, ebx                       ; ebx = 第幾個封路格
SealLoop:
    movzx eax, g_sealCells[ebx * 2]     ; x
    movzx edx, g_sealCells[ebx * 2 + 1] ; y
    .IF (eax != monCX) || (edx != monCY)
        imul edx, edx, MAP_W
        add  edx, eax
        mov  g_map[edx], CELL_STONE
    .ENDIF
    inc  ebx
    cmp  ebx, SEAL_COUNT
    jl   SealLoop

    INVOKE Monster_Retarget             ; 地圖變了，怪物重新找路（避免往剛封住的格子走）
    ret
CollapsePassages ENDP

END
