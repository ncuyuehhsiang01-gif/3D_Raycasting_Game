TITLE ui.asm - game flow: title screen, pause, presentation toggles
; =============================================================================
;  ui.asm  --  [extra] 遊戲流程：開場畫面、暫停、展示模式開關
; -----------------------------------------------------------------------------
;  負責人：（A 平台與整合）
;
;  遊戲狀態 g_gameState：
;
;      STATE_TITLE --Enter/Space--> STATE_PLAY <--P--> STATE_PAUSE
;                                     |   ^                 |
;                                     +-R-+ <------R--------+
;
;    STATE_TITLE  鏡頭在迷宮裡自動慢慢旋轉，HUD 顯示標題與操作說明
;    STATE_PLAY   正常遊戲（過關畫面也屬於這個狀態，用 g_won 區分）
;    STATE_PAUSE  不執行 UpdateGame，計時停止，畫面變暗
;
;  展示模式開關（任何狀態都可以按，demo 講解用）：
;    1 = 貼圖開/關（關閉時每種牆用單色，看出純 raycasting 的樣子）
;    2 = 霧開/關
;    3 = 暗角開/關
;
;  主迴圈的呼叫方式（main.asm）：
;    Ui_Update 回傳 EAX = 1 才呼叫 UpdateGame；PostProcess 之後呼叫 Ui_DimScreen
; =============================================================================
INCLUDE raycaster.inc

; 這個檔案自己用的副程式
StartGame       PROTO
TitleRotate     PROTO, pX:DWORD, pY:DWORD
ShowToggle      PROTO, flag:DWORD, pOnText:DWORD, pOffText:DWORD

KEY_REPEAT_BIT  = 40000000h             ; WM_KEYDOWN 的 lParam 第 30 位元：按住不放時的自動重複

; ============================================================================
.data
; 開場畫面的鏡頭：站在上方走廊中間，每幀轉 0.006 弧度（約每秒 22 度）
cTitlePosX      REAL8 7.5
cTitlePosY      REAL8 3.5
cTitleCos       REAL8 0.9999820000539999        ; cos(0.006)
cTitleSin       REAL8 0.005999964000064800      ; sin(0.006)

szTexOn         BYTE "[1] Textures: ON", 0
szTexOff        BYTE "[1] Textures: OFF  (pure raycasting)", 0
szFogOn         BYTE "[2] Fog: ON", 0
szFogOff        BYTE "[2] Fog: OFF", 0
szVigOn         BYTE "[3] Vignette: ON", 0
szVigOff        BYTE "[3] Vignette: OFF", 0

; ============================================================================
.code

;-----------------------------------------------------------------------------
Ui_Init PROC
; 進入開場畫面：把鏡頭放到開場位置。必須在 InitGame 之後呼叫（沿用它設定的 dir / plane）。
;-----------------------------------------------------------------------------
    mov  g_gameState, STATE_TITLE
    fld  cTitlePosX
    fstp g_posX
    fld  cTitlePosY
    fstp g_posY
    ret
Ui_Init ENDP

;-----------------------------------------------------------------------------
Ui_Update PROC
; 每幀在 UpdateGame 之前呼叫
; 回傳：EAX = 1 → 這一幀要執行 UpdateGame；0 → 不要（開場畫面、暫停中）
;-----------------------------------------------------------------------------
    mov  eax, g_gameState
    .IF eax == STATE_TITLE
        ; 開場畫面：dir 和 plane 一起轉一點點，鏡頭就會在迷宮裡慢慢環顧
        INVOKE TitleRotate, OFFSET g_dirX, OFFSET g_dirY
        INVOKE TitleRotate, OFFSET g_planeX, OFFSET g_planeY
        xor  eax, eax
    .ELSEIF eax == STATE_PAUSE
        xor  eax, eax
    .ELSE
        mov  eax, 1
    .ENDIF
    ret
Ui_Update ENDP

;-----------------------------------------------------------------------------
Ui_OnKey PROC vk:DWORD, keyFlags:DWORD
; 處理「按一下觸發一次」的按鍵（由 WndProc 的 WM_KEYDOWN 呼叫）
;   vk       = 虛擬按鍵碼（wParam）
;   keyFlags = WM_KEYDOWN 的 lParam，用來忽略按住不放時的自動重複
;-----------------------------------------------------------------------------
    test keyFlags, KEY_REPEAT_BIT       ; 按住不放的重複訊息：不處理，避免開關一直跳
    jnz  KeyDone

    mov  eax, vk

    ; ---- 任何狀態都可以用的按鍵 ----
    .IF eax == VK_TAB                   ; Tab：除錯資訊
        xor  g_showDebug, 1
        jmp  KeyDone
    .ELSEIF eax == '1'                  ; 1：貼圖
        xor  g_fxTextures, 1
        INVOKE ShowToggle, g_fxTextures, OFFSET szTexOn, OFFSET szTexOff
        jmp  KeyDone
    .ELSEIF eax == '2'                  ; 2：霧
        xor  g_fxFog, 1
        INVOKE ShowToggle, g_fxFog, OFFSET szFogOn, OFFSET szFogOff
        jmp  KeyDone
    .ELSEIF eax == '3'                  ; 3：暗角
        xor  g_fxVignette, 1
        INVOKE ShowToggle, g_fxVignette, OFFSET szVigOn, OFFSET szVigOff
        jmp  KeyDone
    .ENDIF

    ; ---- 依目前狀態處理 ----
    mov  edx, g_gameState
    .IF edx == STATE_TITLE
        .IF (eax == VK_RETURN) || (eax == VK_SPACE)
            INVOKE StartGame            ; Enter / 空白鍵：開始
        .ENDIF

    .ELSEIF edx == STATE_PLAY
        .IF (eax == 'P') && (g_won == 0)
            INVOKE GetTickCount         ; P：暫停，記下暫停的時間
            mov  g_pauseTick, eax
            mov  g_gameState, STATE_PAUSE
            INVOKE Sound_Play, SND_PAUSE
        .ELSEIF eax == 'R'
            INVOKE StartGame            ; R：重新開始
        .ENDIF

    .ELSEIF edx == STATE_PAUSE
        .IF eax == 'P'
            ; 繼續：把暫停的時間加到起始時間上，計時就像沒經過這段時間一樣
            INVOKE GetTickCount
            sub  eax, g_pauseTick
            add  g_startTick, eax
            mov  g_gameState, STATE_PLAY
            INVOKE Sound_Play, SND_RESUME
        .ELSEIF eax == 'R'
            INVOKE StartGame
        .ENDIF
    .ENDIF

KeyDone:
    ret
Ui_OnKey ENDP

;-----------------------------------------------------------------------------
Ui_DimScreen PROC USES edi
; 開場畫面和暫停時，把整個畫面變暗一半，讓上面的文字更清楚
; 每個分量除以 2：整個像素右移 1 位，再用 7F7F7Fh 清掉從隔壁分量移過來的位元
;-----------------------------------------------------------------------------
    .IF g_gameState != STATE_PLAY
        mov  edi, OFFSET g_frame
        mov  ecx, SCREEN_PIXELS
DimLoop:
        mov  eax, [edi]
        shr  eax, 1
        and  eax, 07F7F7Fh
        mov  [edi], eax
        add  edi, 4
        dec  ecx
        jnz  DimLoop
    .ENDIF
    ret
Ui_DimScreen ENDP

;-----------------------------------------------------------------------------
StartGame PROC
; 開始（或重新開始）一局：重設關卡與玩家，切到遊戲狀態
;-----------------------------------------------------------------------------
    INVOKE InitGame
    mov  g_gameState, STATE_PLAY
    ret
StartGame ENDP

;-----------------------------------------------------------------------------
TitleRotate PROC pX:DWORD, pY:DWORD
; 把向量 (X, Y) 轉 0.006 弧度（開場畫面專用，比遊戲中的轉向慢很多）
;   x' = x * cos - y * sin
;   y' = x * sin + y * cos
;-----------------------------------------------------------------------------
    mov  eax, pX
    mov  ecx, pY

    fld  REAL8 PTR [eax]
    fmul cTitleCos
    fld  REAL8 PTR [ecx]
    fmul cTitleSin
    fsubp st(1), st(0)                  ; ST0 = x' = x*cos - y*sin

    fld  REAL8 PTR [eax]
    fmul cTitleSin
    fld  REAL8 PTR [ecx]
    fmul cTitleCos
    faddp st(1), st(0)                  ; ST0 = y'，ST1 = x'

    fstp REAL8 PTR [ecx]                ; 兩個都算完才寫回，不會用到更新到一半的值
    fstp REAL8 PTR [eax]                ; FPU 堆疊清空
    ret
TitleRotate ENDP

;-----------------------------------------------------------------------------
ShowToggle PROC flag:DWORD, pOnText:DWORD, pOffText:DWORD
; 依開關目前的值，在畫面上方顯示「ON」或「OFF」的訊息
;-----------------------------------------------------------------------------
    .IF flag != 0
        INVOKE SetMessage, pOnText
    .ELSE
        INVOKE SetMessage, pOffText
    .ENDIF
    ret
ShowToggle ENDP

END
