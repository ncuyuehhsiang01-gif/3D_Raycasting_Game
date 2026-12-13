TITLE main.asm - entry point, window, main loop
; =============================================================================
;  main.asm  --  程式進入點、建立視窗、訊息處理、主迴圈
; -----------------------------------------------------------------------------
;  負責人：（平台）
;  對應 C++ 原型：WinMain、WndProc
;
;  主迴圈每一幀的順序（改順序前先跟大家討論）：
;      [Ui_Update] → UpdateGame → [Monster_Update] → RenderBackground → RenderWalls
;      → [RenderMonster] → PostProcess → [Ui_DimScreen] → RenderMinimap → Gfx_Present
;  [extra] RenderMonster 放在 RenderWalls 之後（要用到 g_zBuffer）、PostProcess 之前
;          （怪物也會被暗角和閃光影響）。
;  [extra] Ui_Update 在開場畫面 / 暫停時回傳 0，這一幀就不執行 UpdateGame；
;          開場畫面不畫小地圖。
;
;  課程工具用 /subsystem:console 連結，所以執行時會多一個主控台視窗，
;  可以用 Irvine32 的 WriteString / WriteDec / DumpRegs 印除錯訊息。
; =============================================================================
INCLUDE raycaster.inc

; 課程 make.bat 使用 /entry:start，進入點必須叫 start（照課程範本寫法）
main EQU start@0

; 視窗樣式：有標題列、關閉鈕、最小化鈕，不能調整大小
WINDOW_STYLE = WS_OVERLAPPED OR WS_CAPTION OR WS_SYSMENU OR WS_MINIMIZEBOX

; ============================================================================
.data
szClassName     BYTE "AsmRaycasterWnd", 0
szTitle         BYTE "3D Raycasting Escape - x86 Assembly Final Project", 0
szBoot          BYTE "[main] starting...", 0Dh, 0Ah, 0
szGdiOk         BYTE "[main] gdi32 loaded", 0Dh, 0Ah, 0
szWinOk         BYTE "[main] window created, entering main loop", 0Dh, 0Ah, 0
szBye           BYTE "[main] bye", 0Dh, 0Ah, 0
szErrCaption    BYTE "Raycaster - Error", 0
szErrGdi        BYTE "Cannot load gdi32.dll functions.", 0
szErrClass      BYTE "RegisterClassA failed.", 0
szErrWindow     BYTE "CreateWindowExA failed.", 0

mainWc          WNDCLASS <>
mainMsg         MSGStruct <>
mainRect        RECT <>
hMainWnd        DWORD 0
hInstance       DWORD 0
winWidth        DWORD 0
winHeight       DWORD 0
lastFrame       DWORD 0
fpsTimer        DWORD 0
frameCount      DWORD 0

; ============================================================================
.code

;-----------------------------------------------------------------------------
main PROC
; 程式進入點：初始化 → 主迴圈 → 結束
;-----------------------------------------------------------------------------
    mov  edx, OFFSET szBoot
    call WriteString

    ; ---- 1. 動態載入 GDI 函式 ----
    INVOKE Gdi_Load
    .IF eax == 0
        INVOKE MessageBoxA, NULL, ADDR szErrGdi, ADDR szErrCaption, MB_OK
        jmp  Quit
    .ENDIF
    mov  edx, OFFSET szGdiOk
    call WriteString

    ; ---- 2. 註冊視窗類別 ----
    INVOKE GetModuleHandleA, NULL
    mov  hInstance, eax
    mov  mainWc.wcStyle, 0
    mov  mainWc.wcWndProc, OFFSET WndProc
    mov  mainWc.wcClsExtra, 0
    mov  mainWc.wcWndExtra, 0
    mov  mainWc.wcInstance, eax
    mov  mainWc.wcIcon, 0
    INVOKE LoadCursorA, NULL, IDC_ARROW
    mov  mainWc.wcCursor, eax
    mov  mainWc.wcBackground, 0                 ; 背景由我們自己畫
    mov  mainWc.wcMenuName, 0
    mov  mainWc.wcClassName, OFFSET szClassName
    INVOKE RegisterClassA, ADDR mainWc
    .IF eax == 0
        INVOKE MessageBoxA, NULL, ADDR szErrClass, ADDR szErrCaption, MB_OK
        jmp  Quit
    .ENDIF

    ; ---- 3. 算出視窗外框大小，讓「畫面區」剛好 WIN_W x WIN_H ----
    mov  mainRect.rcLeft, 0
    mov  mainRect.rcTop, 0
    mov  mainRect.rcRight, WIN_W
    mov  mainRect.rcBottom, WIN_H
    INVOKE AdjustWindowRect, ADDR mainRect, WINDOW_STYLE, FALSE
    mov  eax, mainRect.rcRight
    sub  eax, mainRect.rcLeft
    mov  winWidth, eax
    mov  eax, mainRect.rcBottom
    sub  eax, mainRect.rcTop
    mov  winHeight, eax

    ; ---- 4. 建立視窗 ----
    INVOKE CreateWindowExA, 0, ADDR szClassName, ADDR szTitle, WINDOW_STYLE, CW_USEDEFAULT, CW_USEDEFAULT, winWidth, winHeight, NULL, NULL, hInstance, NULL
    .IF eax == 0
        INVOKE MessageBoxA, NULL, ADDR szErrWindow, ADDR szErrCaption, MB_OK
        jmp  Quit
    .ENDIF
    mov  hMainWnd, eax
    INVOKE ShowWindow, hMainWnd, SW_SHOW
    INVOKE UpdateWindow, hMainWnd

    ; ---- 5. 初始化各模組 ----
    INVOKE Gfx_Init, hMainWnd
    INVOKE InitTables
    INVOKE InitGame
    INVOKE Record_Load                          ; [extra] 讀最佳紀錄
    INVOKE Sound_Init                           ; [extra] 載入音效（失敗就靜音）
    INVOKE Ui_Init                              ; [extra] 從開場畫面開始（要在 InitGame 之後）

    mov  edx, OFFSET szWinOk
    call WriteString

    INVOKE GetTickCount
    mov  lastFrame, eax
    mov  fpsTimer, eax

    ; ---- 6. 主迴圈 ----
MainLoop:
    ; (a) 先把所有等待中的視窗訊息處理完
PumpMessages:
    INVOKE PeekMessageA, ADDR mainMsg, NULL, 0, 0, PM_REMOVE
    test eax, eax
    jz   CheckFrameTime
    cmp  mainMsg.msgMessage, WM_QUIT
    je   Shutdown
    INVOKE TranslateMessage, ADDR mainMsg
    INVOKE DispatchMessageA, ADDR mainMsg
    jmp  PumpMessages

    ; (b) 還沒到下一幀就休息 1 ms
CheckFrameTime:
    INVOKE GetTickCount
    mov  ecx, eax
    sub  ecx, lastFrame
    cmp  ecx, FRAME_MS
    jae  DoFrame
    INVOKE Sleep, 1
    jmp  MainLoop

    ; (c) 更新 → 算圖 → 顯示
DoFrame:
    mov  lastFrame, eax

    INVOKE Ui_Update                            ; [extra] 開場 / 暫停時回傳 0
    .IF eax != 0
        INVOKE UpdateGame
        INVOKE Monster_Update                   ; [extra] 怪物 AI、閃光燈、被抓判定
    .ENDIF
    INVOKE RenderBackground
    INVOKE RenderWalls
    INVOKE RenderMonster                        ; [extra] 怪物 sprite（用 RenderWalls 填好的 g_zBuffer）
    INVOKE PostProcess
    INVOKE Ui_DimScreen                         ; [extra] 開場 / 暫停時畫面變暗
    .IF g_gameState != STATE_TITLE              ; [extra] 開場畫面不畫小地圖
        INVOKE RenderMinimap
    .ENDIF
    INVOKE Gfx_Present, hMainWnd

    ; (d) 每秒更新一次 FPS
    inc  frameCount
    mov  eax, lastFrame
    sub  eax, fpsTimer
    cmp  eax, 1000
    jb   MainLoop
    mov  eax, frameCount
    mov  g_fps, eax
    mov  frameCount, 0
    mov  eax, lastFrame
    mov  fpsTimer, eax
    jmp  MainLoop

Shutdown:
    INVOKE Gfx_Shutdown
Quit:
    mov  edx, OFFSET szBye
    call WriteString
    INVOKE ExitProcess, 0
main ENDP

;-----------------------------------------------------------------------------
WndProc PROC hWnd:DWORD, uMsg:DWORD, wParam:DWORD, lParam:DWORD
; 視窗訊息處理：只處理「按一下就觸發一次」的按鍵；
; 「按住持續移動」的按鍵由 UpdateGame 用 IsKeyDown 每幀檢查。
; [extra] Esc 以外的按鍵（Enter、P、R、Tab、1/2/3）交給 ui.asm 的 Ui_OnKey，
;         它會依目前的遊戲狀態決定要做什麼。
;-----------------------------------------------------------------------------
    mov  eax, uMsg

    .IF eax == WM_KEYDOWN
        mov  eax, wParam
        .IF eax == VK_ESCAPE                    ; Esc：離開
            INVOKE DestroyWindow, hWnd
        .ELSE
            INVOKE Ui_OnKey, wParam, lParam
        .ENDIF
        xor  eax, eax
        ret

    .ELSEIF eax == WM_PAINT
        INVOKE ValidateRect, hWnd, NULL         ; 畫面由主迴圈負責，告訴系統「已處理」
        xor  eax, eax
        ret

    .ELSEIF eax == WM_DESTROY
        INVOKE PostQuitMessage, 0
        xor  eax, eax
        ret
    .ENDIF

    INVOKE DefWindowProcA, hWnd, uMsg, wParam, lParam
    ret
WndProc ENDP

END main
