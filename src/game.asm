TITLE game.asm - game logic: init, input, movement, interaction
; =============================================================================
;  game.asm  --  遊戲邏輯
; -----------------------------------------------------------------------------
;  負責人：（組員 B）
;  對應 C++ 原型（raycaster_v2.cpp）：
;      InitGame、SetMessage、Flash、IsWalkable、Interact、TryMove、Rotate、UpdateGame
;
;  目前狀態：
;      [完成] InitGame、SetMessage、FlashScreen
;      [部分] UpdateGame：閃光倒數、地平線計算已完成；移動 / 轉向 / 晃動待寫
;      [待寫] IsWalkable、Interact、TryMove、Rotate（下方有空殼與說明）
;
;  浮點運算小抄（x87 FPU）：
;      fld  a          ; 推入 a           ST0 = a
;      fadd b          ; ST0 = ST0 + b
;      fmul b          ; ST0 = ST0 * b
;      fstp a          ; 存回 a 並彈出（記得每個 fld 都要有對應的彈出）
;      fistp n         ; ST0 轉成整數存到 n（四捨五入）並彈出
;      比較：fld a / fcomp b / fnstsw ax / sahf，之後用 ja / jb / je 判斷
;            （MASM 6.11 不支援 FCOMI，只能用這個寫法）
;      小數轉整數要「無條件捨去」（C++ 的 (int)）：見 FloorToInt 的說明
; =============================================================================
INCLUDE raycaster.inc

; 這個檔案自己用的副程式
IsWalkable  PROTO, cellX:SDWORD, cellY:SDWORD
Interact    PROTO, cellX:SDWORD, cellY:SDWORD
TryMove     PROTO
Rotate      PROTO, dirSign:SDWORD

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
szMsgStart  BYTE "Find the KEY, open the DOOR, reach the EXIT!", 0
szMsgKey    BYTE "Got the KEY! Now find the door.", 0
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
    ; ---- (1) 閃光倒數（過關後也要繼續淡出）----
    .IF g_flashFrames != 0
        dec  g_flashFrames
    .ENDIF

    ; ---- (2) 玩家操作（還沒過關才處理）----
    .IF g_won == 0
        ; TODO(B)：對照 raycaster_v2.cpp 的 UpdateGame
        ;   a. 記下舊位置 oldX、oldY
        ;   b. INVOKE IsKeyDown, 'W'（或 VK_UP）
        ;        按住 → moveDX = dirX * cMoveSpeed，moveDY = dirY * cMoveSpeed，INVOKE TryMove
        ;   c. 'S' / VK_DOWN：同上，但乘上負號（可用 FCHS 變號）
        ;   d. 'A' / VK_LEFT：INVOKE Rotate, -1
        ;      'D' / VK_RIGHT：INVOKE Rotate, 1
        ;   e. 走路晃動：位置有變，或 g_bobIndex 不是 BOB_STEPS/2 的倍數
        ;        → g_bobIndex = (g_bobIndex + 1) AND (BOB_STEPS - 1)
    .ENDIF

    ; ---- (3) 地平線 = 畫面中線 + 晃動量 ----
    mov  eax, g_bobIndex
    mov  eax, g_bobTable[eax * 4]
    add  eax, SCREEN_H / 2
    mov  g_horizon, eax
    ret
UpdateGame ENDP

;-----------------------------------------------------------------------------
IsWalkable PROC cellX:SDWORD, cellY:SDWORD
; 某格能不能走進去？
; 回傳：EAX = 1 可以（在地圖內且是 CELL_EMPTY）；0 不行
;-----------------------------------------------------------------------------
    ; TODO(B)：
    ;   1. 超出 0 ~ MAP_W-1 / 0 ~ MAP_H-1 → 回傳 0
    ;   2. eax = cellY * MAP_W + cellX，讀 g_map[eax]
    ;   3. 是 CELL_EMPTY 回傳 1，否則 0
    xor  eax, eax
    ret
IsWalkable ENDP

;-----------------------------------------------------------------------------
Interact PROC cellX:SDWORD, cellY:SDWORD
; 玩家撞到某格時的互動
;-----------------------------------------------------------------------------
    ; TODO(B)：對照 C++ 的 Interact
    ;   CELL_KEY  → 該格改成 CELL_EMPTY、g_hasKey = 1
    ;               INVOKE SetMessage, OFFSET szMsgKey
    ;               INVOKE FlashScreen, FLASH_KEY_COLOR, FLASH_KEY_FRAMES
    ;   CELL_DOOR → 有鑰匙：改成 CELL_EMPTY、訊息 szMsgOpen、白光
    ;               沒鑰匙：訊息 szMsgLocked
    ;   CELL_EXIT → 若 g_won == 0：g_won = 1、g_endTick = GetTickCount、綠光
    ret
Interact ENDP

;-----------------------------------------------------------------------------
TryMove PROC
; 依 moveDX、moveDY 移動玩家；x、y 分開檢查碰撞（可以貼著牆滑行）
;-----------------------------------------------------------------------------
    ; TODO(B)：對照 C++ 的 TryMove
    ;   X 方向（moveDX != 0 時）：
    ;     nx = posX + moveDX
    ;     檢查格 cx = (int)(nx + (moveDX > 0 ? cRadius : -cRadius))，cy = (int)posY
    ;     可走 → posX = nx；不可走 → INVOKE Interact, cx, cy
    ;   Y 方向同理
    ;   提示：座標一定是正數，所以「無條件捨去」可以用 fistp 前先減 0.5，
    ;         或暫時把 FPU 捨入模式改成「截斷」（fnstcw / fldcw）
    ret
TryMove ENDP

;-----------------------------------------------------------------------------
Rotate PROC dirSign:SDWORD
; 轉向：dirSign = 1 右轉，-1 左轉。同時旋轉 dir 和 plane 兩個向量。
;   x' = x * cos - y * sin
;   y' = x * sin + y * cos      （左轉時 sin 用負值）
;-----------------------------------------------------------------------------
    ; TODO(B)：對照 C++ 的 Rotate，用 cRotCos、cRotSin
    ret
Rotate ENDP

END
