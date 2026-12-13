TITLE gdi.asm - GDI loader, presenting the frame, HUD
; =============================================================================
;  gdi.asm  --  動態載入 GDI、把像素緩衝區顯示到視窗、畫 HUD 文字、讀鍵盤
; -----------------------------------------------------------------------------
;  負責人：（平台）
;  對應 C++ 原型：Present、DrawTextShadow、KeyDown，以及 WinMain 裡建立 DC 的部分
;
;  為什麼要「動態載入」？
;    課程工具（MASM 6.11 + LINK 5.10）沒有附 gdi32.lib，新版 SDK 的 lib 格式
;    舊 LINK 也不一定讀得懂。所以改成程式執行時：
;      1. LoadLibraryA("gdi32.dll")          取得 DLL
;      2. GetProcAddress(DLL, "函式名稱")     取得每個函式的位址
;      3. 存進函式指標變數，之後用 INVOKE 指標變數 呼叫
;    LoadLibraryA、GetProcAddress 在 kernel32 裡，課程工具就有。
;
;  注意：Irvine32 自己也有一個 SetTextColor（設定主控台文字顏色），
;        GDI 的版本在這裡叫 pSetTextColor，不要搞混。
; =============================================================================
INCLUDE raycaster.inc

; ============================================================================
;  GDI 函式的「型別」：先宣告函式長相（TYPEDEF PROTO），再宣告指向它的指標型別
; ============================================================================
T_CreateCompatibleDC     TYPEDEF PROTO :DWORD
T_CreateCompatibleBitmap TYPEDEF PROTO :DWORD, :DWORD, :DWORD
T_SelectObject           TYPEDEF PROTO :DWORD, :DWORD
T_DeleteObject           TYPEDEF PROTO :DWORD
T_DeleteDC               TYPEDEF PROTO :DWORD
T_StretchDIBits          TYPEDEF PROTO :DWORD, :DWORD, :DWORD, :DWORD, :DWORD, :DWORD, :DWORD, :DWORD, :DWORD, :DWORD, :DWORD, :DWORD, :DWORD
T_BitBlt                 TYPEDEF PROTO :DWORD, :DWORD, :DWORD, :DWORD, :DWORD, :DWORD, :DWORD, :DWORD, :DWORD
T_SetStretchBltMode      TYPEDEF PROTO :DWORD, :DWORD
T_SetBkMode              TYPEDEF PROTO :DWORD, :DWORD
T_SetTextColor           TYPEDEF PROTO :DWORD, :DWORD
T_TextOutA               TYPEDEF PROTO :DWORD, :DWORD, :DWORD, :DWORD, :DWORD
T_CreateFontA            TYPEDEF PROTO :DWORD, :DWORD, :DWORD, :DWORD, :DWORD, :DWORD, :DWORD, :DWORD, :DWORD, :DWORD, :DWORD, :DWORD, :DWORD, :DWORD
T_GetTextExtentPoint32A  TYPEDEF PROTO :DWORD, :DWORD, :DWORD, :DWORD    ; [extra] 量文字寬度（置中用）

P_CreateCompatibleDC     TYPEDEF PTR T_CreateCompatibleDC
P_CreateCompatibleBitmap TYPEDEF PTR T_CreateCompatibleBitmap
P_SelectObject           TYPEDEF PTR T_SelectObject
P_DeleteObject           TYPEDEF PTR T_DeleteObject
P_DeleteDC               TYPEDEF PTR T_DeleteDC
P_StretchDIBits          TYPEDEF PTR T_StretchDIBits
P_BitBlt                 TYPEDEF PTR T_BitBlt
P_SetStretchBltMode      TYPEDEF PTR T_SetStretchBltMode
P_SetBkMode              TYPEDEF PTR T_SetBkMode
P_SetTextColor           TYPEDEF PTR T_SetTextColor
P_TextOutA               TYPEDEF PTR T_TextOutA
P_CreateFontA            TYPEDEF PTR T_CreateFontA
P_GetTextExtentPoint32A  TYPEDEF PTR T_GetTextExtentPoint32A

; 這個檔案自己用的副程式
DrawHud     PROTO
HudText     PROTO, tx:SDWORD, ty:SDWORD, pStr:DWORD, color:DWORD
; [extra] 包裝功能用
DrawTitle       PROTO
HudTextCenter   PROTO, ty:SDWORD, pStr:DWORD, color:DWORD
SplitMs         PROTO, ms:DWORD
FormatBest      PROTO
OnOffText       PROTO, flag:DWORD

; GetTextExtentPoint32A 回傳的文字大小（不能取名 SIZE，那是 MASM 的保留字）
TEXTEXTENT STRUCT
    extCX   SDWORD ?
    extCY   SDWORD ?
TEXTEXTENT ENDS

; ============================================================================
.data
szGdi32     BYTE "gdi32.dll", 0
szMissing   BYTE "[gdi] cannot find function: ", 0
szNoDll     BYTE "[gdi] LoadLibraryA(gdi32.dll) failed", 0Dh, 0Ah, 0

; --- GDI 函式名稱（必須和 DLL 匯出的名稱完全相同，大小寫也要一樣）---
szCreateCompatibleDC     BYTE "CreateCompatibleDC", 0
szCreateCompatibleBitmap BYTE "CreateCompatibleBitmap", 0
szSelectObject           BYTE "SelectObject", 0
szDeleteObject           BYTE "DeleteObject", 0
szDeleteDC               BYTE "DeleteDC", 0
szStretchDIBits          BYTE "StretchDIBits", 0
szBitBlt                 BYTE "BitBlt", 0
szSetStretchBltMode      BYTE "SetStretchBltMode", 0
szSetBkMode              BYTE "SetBkMode", 0
szSetTextColor           BYTE "SetTextColor", 0
szTextOutA               BYTE "TextOutA", 0
szCreateFontA            BYTE "CreateFontA", 0
szGetTextExtentPoint32A  BYTE "GetTextExtentPoint32A", 0

; --- 函式指標（Gdi_Load 填入）---
pCreateCompatibleDC      P_CreateCompatibleDC 0
pCreateCompatibleBitmap  P_CreateCompatibleBitmap 0
pSelectObject            P_SelectObject 0
pDeleteObject            P_DeleteObject 0
pDeleteDC                P_DeleteDC 0
pStretchDIBits           P_StretchDIBits 0
pBitBlt                  P_BitBlt 0
pSetStretchBltMode       P_SetStretchBltMode 0
pSetBkMode               P_SetBkMode 0
pSetTextColor            P_SetTextColor 0
pTextOutA                P_TextOutA 0
pCreateFontA             P_CreateFontA 0
pGetTextExtentPoint32A   P_GetTextExtentPoint32A 0

; --- 載入表：每一筆 = (名稱字串位址, 指標變數位址)，Gdi_Load 用迴圈逐筆處理 ---
gdiTable LABEL DWORD
    DWORD OFFSET szCreateCompatibleDC,     OFFSET pCreateCompatibleDC
    DWORD OFFSET szCreateCompatibleBitmap, OFFSET pCreateCompatibleBitmap
    DWORD OFFSET szSelectObject,           OFFSET pSelectObject
    DWORD OFFSET szDeleteObject,           OFFSET pDeleteObject
    DWORD OFFSET szDeleteDC,               OFFSET pDeleteDC
    DWORD OFFSET szStretchDIBits,          OFFSET pStretchDIBits
    DWORD OFFSET szBitBlt,                 OFFSET pBitBlt
    DWORD OFFSET szSetStretchBltMode,      OFFSET pSetStretchBltMode
    DWORD OFFSET szSetBkMode,              OFFSET pSetBkMode
    DWORD OFFSET szSetTextColor,           OFFSET pSetTextColor
    DWORD OFFSET szTextOutA,               OFFSET pTextOutA
    DWORD OFFSET szCreateFontA,            OFFSET pCreateFontA
    DWORD OFFSET szGetTextExtentPoint32A,  OFFSET pGetTextExtentPoint32A
GDI_COUNT = ($ - gdiTable) / 8

; --- 像素緩衝區的格式：32-bit、由上往下（高度給負值）---
bmiHeader   BITMAPINFOHEADER <SIZEOF BITMAPINFOHEADER, SCREEN_W, -SCREEN_H, 1, 32, BI_RGB, 0, 0, 0, 0, 0>
bmiColors   DWORD 0                     ; BITMAPINFO 後面的調色盤欄位（32-bit 用不到）

hGdi32      DWORD 0
hMemDC      DWORD 0                     ; 雙緩衝用的記憶體 DC
hMemBmp     DWORD 0
hFont       DWORD 0
hFontBig    DWORD 0                     ; [extra] 標題、PAUSED 用的大字型
szFontName  BYTE "Consolas", 0

; --- HUD 文字 ---
szYes       BYTE "YES", 0
szNo        BYTE "NO", 0
fmtStatus   BYTE "KEY: %s    TIME: %d.%d s", 0
fmtPos      BYTE "pos (%d.%02d, %d.%02d)", 0
fmtAngle    BYTE "angle %d deg", 0
fmtFps      BYTE "fps %d", 0
fmtWin      BYTE "YOU ESCAPED!  Time: %d.%d s", 0
szRestart   BYTE "Press R to restart", 0

; --- [extra] 包裝功能的文字 ---
fmtBest     BYTE "BEST: %d.%d s", 0
fmtBestNone BYTE "BEST: --", 0
bestBuf     BYTE 32 DUP(0)
szNewRecord BYTE "*** NEW RECORD! ***", 0
szOn        BYTE "ON", 0
szOff       BYTE "OFF", 0
fmtFxTex    BYTE "[1] texture  %s", 0
fmtFxFog    BYTE "[2] fog      %s", 0
fmtFxVig    BYTE "[3] vignette %s", 0
szPaused    BYTE "PAUSED", 0
szResume    BYTE "Press P to resume   R to restart", 0
szTitle1    BYTE "3D RAYCASTING ESCAPE", 0
szTitle2    BYTE "x86 Assembly (MASM) Final Project", 0
szHelp1     BYTE "W/S Move   A/D Turn   SPACE Flashlight   P Pause   R Restart", 0
szHelp2     BYTE "1/2/3  Texture/Fog/Vignette    Tab  Debug    Esc  Quit", 0
szGoal      BYTE "Get the KEY, escape the SAMURAI, reach the EXIT!", 0
szFlashReady BYTE "FLASH: READY", 0                   ; [extra] 閃光燈狀態
fmtFlashCD  BYTE "FLASH: %d.%d s", 0
szPressKey  BYTE "- Press ENTER to start -", 0
hudBuf      BYTE 128 DUP(0)

c100        REAL8 100.0
cRadToDeg   REAL8 57.29577951308232     ; 180 / pi

; ============================================================================
.code

;-----------------------------------------------------------------------------
Gdi_Load PROC USES ebx esi
; 載入 gdi32.dll，並依照 gdiTable 取得所有函式位址。
; 回傳：EAX = 1 成功；0 失敗（失敗原因會印在主控台）
;-----------------------------------------------------------------------------
    INVOKE LoadLibraryA, ADDR szGdi32
    test eax, eax
    jz   NoDll
    mov  hGdi32, eax

    mov  esi, OFFSET gdiTable           ; esi -> 目前這一筆
    mov  ebx, GDI_COUNT                 ; ebx = 剩幾筆
NextFunc:
    INVOKE GetProcAddress, hGdi32, DWORD PTR [esi]
    test eax, eax
    jz   Missing
    mov  edx, [esi + 4]                 ; edx = 指標變數的位址
    mov  [edx], eax                     ; 存入函式位址
    add  esi, 8
    dec  ebx
    jnz  NextFunc

    mov  eax, 1
    ret

Missing:
    mov  edx, OFFSET szMissing
    call WriteString
    mov  edx, [esi]
    call WriteString
    call Crlf
    xor  eax, eax
    ret

NoDll:
    mov  edx, OFFSET szNoDll
    call WriteString
    xor  eax, eax
    ret
Gdi_Load ENDP

;-----------------------------------------------------------------------------
Gfx_Init PROC hWnd:DWORD
; 建立和視窗一樣大的記憶體 DC（雙緩衝），以及 HUD 用的字型
;-----------------------------------------------------------------------------
    LOCAL hWinDC:DWORD

    INVOKE GetDC, hWnd
    mov  hWinDC, eax
    INVOKE pCreateCompatibleDC, hWinDC
    mov  hMemDC, eax
    INVOKE pCreateCompatibleBitmap, hWinDC, WIN_W, WIN_H
    mov  hMemBmp, eax
    INVOKE pSelectObject, hMemDC, hMemBmp
    INVOKE pSetStretchBltMode, hMemDC, COLORONCOLOR     ; 最近鄰放大：快，有像素風
    INVOKE ReleaseDC, hWnd, hWinDC

    INVOKE pCreateFontA, 22, 0, 0, 0, FW_BOLD, 0, 0, 0, DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, DEFAULT_QUALITY, FIXED_PITCH OR FF_MODERN, ADDR szFontName
    mov  hFont, eax

    ; [extra] 大字型：開場標題、PAUSED
    INVOKE pCreateFontA, 56, 0, 0, 0, FW_BOLD, 0, 0, 0, DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, DEFAULT_QUALITY, FIXED_PITCH OR FF_MODERN, ADDR szFontName
    mov  hFontBig, eax
    ret
Gfx_Init ENDP

;-----------------------------------------------------------------------------
Gfx_Shutdown PROC
; 釋放 Gfx_Init 建立的 GDI 物件
;-----------------------------------------------------------------------------
    .IF hFont != 0
        INVOKE pDeleteObject, hFont
    .ENDIF
    .IF hFontBig != 0
        INVOKE pDeleteObject, hFontBig
    .ENDIF
    .IF hMemBmp != 0
        INVOKE pDeleteObject, hMemBmp
    .ENDIF
    .IF hMemDC != 0
        INVOKE pDeleteDC, hMemDC
    .ENDIF
    ret
Gfx_Shutdown ENDP

;-----------------------------------------------------------------------------
Gfx_Present PROC hWnd:DWORD
; 每幀最後呼叫：
;   g_frame --(放大 3 倍)--> 記憶體 DC --(寫 HUD 文字)--> 一次貼到視窗（不閃爍）
;-----------------------------------------------------------------------------
    LOCAL hWinDC:DWORD

    INVOKE pStretchDIBits, hMemDC, 0, 0, WIN_W, WIN_H, 0, 0, SCREEN_W, SCREEN_H, ADDR g_frame, ADDR bmiHeader, DIB_RGB_COLORS, SRCCOPY

    INVOKE pSetBkMode, hMemDC, BK_TRANSPARENT
    INVOKE pSelectObject, hMemDC, hFont
    INVOKE DrawHud

    INVOKE GetDC, hWnd
    mov  hWinDC, eax
    INVOKE pBitBlt, hWinDC, 0, 0, WIN_W, WIN_H, hMemDC, 0, 0, SRCCOPY
    INVOKE ReleaseDC, hWnd, hWinDC
    ret
Gfx_Present ENDP

;-----------------------------------------------------------------------------
DrawHud PROC USES ebx esi edi
; 畫所有 HUD 文字：鑰匙、計時與最佳紀錄、畫面訊息、除錯資訊、過關畫面、暫停畫面
; [extra] 開場畫面時改畫標題頁（DrawTitle）
;-----------------------------------------------------------------------------
    LOCAL secs:DWORD, tenths:DWORD, tmpA:SDWORD, tmpB:SDWORD

    ; ---- [extra] 開場畫面：只畫標題頁 ----
    .IF g_gameState == STATE_TITLE
        INVOKE DrawTitle
        ret
    .ENDIF

    ; ---- 經過時間（過關後停在過關那一刻；[extra] 暫停時停在按下暫停那一刻）----
    .IF g_won != 0
        mov  eax, g_endTick
    .ELSEIF g_gameState == STATE_PAUSE
        mov  eax, g_pauseTick
    .ELSE
        INVOKE GetTickCount
    .ENDIF
    sub  eax, g_startTick               ; eax = 經過毫秒
    INVOKE SplitMs, eax                 ; eax = 秒，edx = 十分之一秒
    mov  secs, eax
    mov  tenths, edx

    ; ---- 左下角：鑰匙與時間，[extra] 右邊是最佳紀錄 ----
    .IF g_hasKey != 0
        mov  ebx, OFFSET szYes
        mov  esi, HUD_GOLD
    .ELSE
        mov  ebx, OFFSET szNo
        mov  esi, HUD_LIGHT
    .ENDIF
    INVOKE wsprintf, ADDR hudBuf, ADDR fmtStatus, ebx, secs, tenths
    INVOKE HudText, 12, WIN_H - 34, ADDR hudBuf, esi
    INVOKE FormatBest
    INVOKE HudText, 420, WIN_H - 34, ADDR bestBuf, HUD_LIGHT

    ; ---- [extra] 閃光燈：可以用就顯示 READY，否則顯示剩幾秒 ----
    .IF g_flashCD == 0
        INVOKE HudText, 650, WIN_H - 34, ADDR szFlashReady, HUD_GOLD
    .ELSE
        mov  eax, g_flashCD             ; 剩餘幀數 → 毫秒 = 幀數 * 1000 / FRAMES_PER_SEC
        imul eax, eax, 1000
        xor  edx, edx
        mov  ecx, FRAMES_PER_SEC
        div  ecx
        INVOKE SplitMs, eax
        INVOKE wsprintf, ADDR hudBuf, ADDR fmtFlashCD, eax, edx
        INVOKE HudText, 650, WIN_H - 34, ADDR hudBuf, HUD_LIGHT
    .ENDIF

    ; ---- 上方：暫時訊息（MSG_SHOW_MS 毫秒內才顯示）----
    .IF g_msgPtr != 0
        INVOKE GetTickCount
        sub  eax, g_msgTick
        .IF eax < MSG_SHOW_MS
            INVOKE HudText, 220, 12, g_msgPtr, HUD_WHITE
        .ENDIF
    .ENDIF

    ; ---- 右上：除錯資訊（Tab 切換）----
    .IF g_showDebug != 0
        ; 座標：乘 100 轉成整數，再拆成整數部分和小數兩位
        fld  g_posX
        fmul c100
        fistp tmpA
        fld  g_posY
        fmul c100
        fistp tmpB
        mov  ecx, 100
        mov  eax, tmpA
        cdq
        idiv ecx
        mov  esi, eax                   ; x 整數部分
        mov  edi, edx                   ; x 小數兩位
        mov  eax, tmpB
        cdq
        idiv ecx                        ; eax = y 整數部分，edx = y 小數兩位
        INVOKE wsprintf, ADDR hudBuf, ADDR fmtPos, esi, edi, eax, edx
        INVOKE HudText, WIN_W - 230, 210, ADDR hudBuf, HUD_DEBUG

        ; 角度 = atan2(dirY, dirX) * 180 / pi
        fld  g_dirY                     ; ST(1) = y
        fld  g_dirX                     ; ST(0) = x
        fpatan                          ; ST(0) = atan2(y, x)，並彈出一個
        fmul cRadToDeg
        fistp tmpA                      ; FPU 堆疊清空
        INVOKE wsprintf, ADDR hudBuf, ADDR fmtAngle, tmpA
        INVOKE HudText, WIN_W - 230, 234, ADDR hudBuf, HUD_DEBUG

        INVOKE wsprintf, ADDR hudBuf, ADDR fmtFps, g_fps
        INVOKE HudText, WIN_W - 230, 258, ADDR hudBuf, HUD_DEBUG

        ; [extra] 展示開關目前的狀態
        INVOKE OnOffText, g_fxTextures
        INVOKE wsprintf, ADDR hudBuf, ADDR fmtFxTex, eax
        INVOKE HudText, WIN_W - 230, 290, ADDR hudBuf, HUD_DEBUG
        INVOKE OnOffText, g_fxFog
        INVOKE wsprintf, ADDR hudBuf, ADDR fmtFxFog, eax
        INVOKE HudText, WIN_W - 230, 314, ADDR hudBuf, HUD_DEBUG
        INVOKE OnOffText, g_fxVignette
        INVOKE wsprintf, ADDR hudBuf, ADDR fmtFxVig, eax
        INVOKE HudText, WIN_W - 230, 338, ADDR hudBuf, HUD_DEBUG
    .ENDIF

    ; ---- 過關畫面（[extra] 置中，並顯示是否破紀錄）----
    .IF g_won != 0
        INVOKE wsprintf, ADDR hudBuf, ADDR fmtWin, secs, tenths
        INVOKE HudTextCenter, WIN_H / 2 - 40, ADDR hudBuf, HUD_WIN
        .IF g_newRecord != 0
            INVOKE HudTextCenter, WIN_H / 2 - 6, ADDR szNewRecord, HUD_GOLD
        .ELSE
            INVOKE FormatBest
            INVOKE HudTextCenter, WIN_H / 2 - 6, ADDR bestBuf, HUD_LIGHT
        .ENDIF
        INVOKE HudTextCenter, WIN_H / 2 + 28, ADDR szRestart, HUD_WHITE
    .ENDIF

    ; ---- [extra] 暫停畫面 ----
    .IF g_gameState == STATE_PAUSE
        INVOKE pSelectObject, hMemDC, hFontBig
        INVOKE HudTextCenter, WIN_H / 2 - 70, ADDR szPaused, HUD_WHITE
        INVOKE pSelectObject, hMemDC, hFont
        INVOKE HudTextCenter, WIN_H / 2 + 10, ADDR szResume, HUD_LIGHT
    .ENDIF
    ret
DrawHud ENDP

;-----------------------------------------------------------------------------
DrawTitle PROC
; [extra] 開場畫面：標題、操作說明、最佳紀錄、閃爍的「按 Enter 開始」
; 背景是 3D 場景（Ui_Update 讓鏡頭慢慢旋轉，Ui_DimScreen 把它變暗）
;-----------------------------------------------------------------------------
    INVOKE pSelectObject, hMemDC, hFontBig
    INVOKE HudTextCenter, 120, ADDR szTitle1, HUD_GOLD
    INVOKE pSelectObject, hMemDC, hFont

    INVOKE HudTextCenter, 195, ADDR szTitle2, HUD_LIGHT
    INVOKE HudTextCenter, 280, ADDR szHelp1, HUD_WHITE
    INVOKE HudTextCenter, 312, ADDR szHelp2, HUD_WHITE
    INVOKE HudTextCenter, 360, ADDR szGoal, HUD_LIGHT

    INVOKE FormatBest
    INVOKE HudTextCenter, 420, ADDR bestBuf, HUD_GOLD

    ; 每 512 ms 切換一次顯示 / 不顯示，做出閃爍效果
    INVOKE GetTickCount
    test eax, 512
    jz   NoBlink
    INVOKE HudTextCenter, 490, ADDR szPressKey, HUD_WIN
NoBlink:
    ret
DrawTitle ENDP

;-----------------------------------------------------------------------------
HudTextCenter PROC USES ebx, ty:SDWORD, pStr:DWORD, color:DWORD
; [extra] 在視窗水平置中的位置畫一行文字（用目前選用的字型量寬度）
;-----------------------------------------------------------------------------
    LOCAL ext:TEXTEXTENT

    INVOKE Str_length, pStr
    mov  ebx, eax                       ; ebx = 字串長度
    INVOKE pGetTextExtentPoint32A, hMemDC, pStr, ebx, ADDR ext
    mov  eax, WIN_W
    sub  eax, ext.extCX
    sar  eax, 1                         ; x = (視窗寬 - 文字寬) / 2
    INVOKE HudText, eax, ty, pStr, color
    ret
HudTextCenter ENDP

;-----------------------------------------------------------------------------
SplitMs PROC ms:DWORD
; [extra] 毫秒拆成「秒」和「十分之一秒」
; 回傳：EAX = 秒，EDX = 十分之一秒（例如 12345 → EAX = 12，EDX = 3）
;-----------------------------------------------------------------------------
    mov  eax, ms
    xor  edx, edx
    mov  ecx, 1000
    div  ecx                            ; eax = 秒，edx = 剩下的毫秒
    push eax
    mov  eax, edx
    xor  edx, edx
    mov  ecx, 100
    div  ecx                            ; eax = 十分之一秒
    mov  edx, eax
    pop  eax
    ret
SplitMs ENDP

;-----------------------------------------------------------------------------
FormatBest PROC
; [extra] 把最佳紀錄寫成文字放進 bestBuf：「BEST: 12.3 s」或還沒有紀錄時「BEST: --」
;-----------------------------------------------------------------------------
    mov  eax, g_bestTime
    .IF eax == 0
        INVOKE wsprintf, ADDR bestBuf, ADDR fmtBestNone
    .ELSE
        INVOKE SplitMs, eax
        INVOKE wsprintf, ADDR bestBuf, ADDR fmtBest, eax, edx
    .ENDIF
    ret
FormatBest ENDP

;-----------------------------------------------------------------------------
OnOffText PROC flag:DWORD
; [extra] 回傳：EAX = "ON" 或 "OFF" 字串的位址
;-----------------------------------------------------------------------------
    .IF flag != 0
        mov  eax, OFFSET szOn
    .ELSE
        mov  eax, OFFSET szOff
    .ENDIF
    ret
OnOffText ENDP

;-----------------------------------------------------------------------------
HudText PROC USES ebx, tx:SDWORD, ty:SDWORD, pStr:DWORD, color:DWORD
; 在 (tx, ty) 畫一行帶黑色陰影的文字（座標是視窗座標 960x600）
;-----------------------------------------------------------------------------
    INVOKE Str_length, pStr
    mov  ebx, eax                       ; ebx = 字串長度

    ; 先在右下偏 2 像素畫黑色陰影
    INVOKE pSetTextColor, hMemDC, HUD_BLACK
    mov  eax, tx
    add  eax, 2
    mov  ecx, ty
    add  ecx, 2
    INVOKE pTextOutA, hMemDC, eax, ecx, pStr, ebx

    ; 再畫本體
    INVOKE pSetTextColor, hMemDC, color
    INVOKE pTextOutA, hMemDC, tx, ty, pStr, ebx
    ret
HudText ENDP

;-----------------------------------------------------------------------------
IsKeyDown PROC vk:DWORD
; 檢查某個按鍵「現在」是否按住（vk 可以是 VK_UP 或 'W' 這類大寫字母）
; 回傳：EAX = 1 按住；0 沒按
;-----------------------------------------------------------------------------
    INVOKE GetAsyncKeyState, vk
    test eax, 8000h                     ; 最高位元 = 目前按住
    setnz al
    movzx eax, al
    ret
IsKeyDown ENDP

END
