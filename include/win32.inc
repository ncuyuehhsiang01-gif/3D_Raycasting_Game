; =============================================================================
;  win32.inc  --  Irvine32.inc / SmallWin.inc 沒有提供的 Win32 宣告
; -----------------------------------------------------------------------------
;  只放 kernel32 / user32 的函式（課程工具附的 Kernel32.Lib、User32.Lib 已確認都有）。
;  gdi32 的函式不在這裡：課程工具沒有 gdi32.lib，所以由 gdi.asm 在執行時
;  用 LoadLibraryA + GetProcAddress 動態取得。
;
;  注意：SmallWin.inc 已宣告 GetTickCount、Sleep、ExitProcess、MessageBoxA、
;        wsprintf、NULL、TRUE、FALSE，這裡不可以重複宣告。
; =============================================================================

; ---------------------------- 結構 -------------------------------------------
RECT STRUCT
    rcLeft      SDWORD ?
    rcTop       SDWORD ?
    rcRight     SDWORD ?
    rcBottom    SDWORD ?
RECT ENDS

POINT STRUCT
    ptX         SDWORD ?
    ptY         SDWORD ?
POINT ENDS

MSGStruct STRUCT
    msgWnd      DWORD ?
    msgMessage  DWORD ?
    msgWparam   DWORD ?
    msgLparam   DWORD ?
    msgTime     DWORD ?
    msgPt       POINT <>
MSGStruct ENDS

WNDCLASS STRUCT
    wcStyle         DWORD ?
    wcWndProc       DWORD ?
    wcClsExtra      DWORD ?
    wcWndExtra      DWORD ?
    wcInstance      DWORD ?
    wcIcon          DWORD ?
    wcCursor        DWORD ?
    wcBackground    DWORD ?
    wcMenuName      DWORD ?
    wcClassName     DWORD ?
WNDCLASS ENDS

BITMAPINFOHEADER STRUCT
    biSize          DWORD ?
    biWidth         SDWORD ?
    biHeight        SDWORD ?
    biPlanes        WORD ?
    biBitCount      WORD ?
    biCompression   DWORD ?
    biSizeImage     DWORD ?
    biXPelsPerMeter SDWORD ?
    biYPelsPerMeter SDWORD ?
    biClrUsed       DWORD ?
    biClrImportant  DWORD ?
BITMAPINFOHEADER ENDS

; ---------------------------- 常數 -------------------------------------------
; 視窗樣式
WS_OVERLAPPED   = 00000000h
WS_CAPTION      = 00C00000h
WS_SYSMENU      = 00080000h
WS_MINIMIZEBOX  = 00020000h
CW_USEDEFAULT   = 80000000h
SW_SHOW         = 5
IDC_ARROW       = 7F00h

; 視窗訊息
WM_DESTROY      = 0002h
WM_PAINT        = 000Fh
WM_CLOSE        = 0010h
WM_QUIT         = 0012h
WM_KEYDOWN      = 0100h
PM_REMOVE       = 0001h

; GDI 常數（函式本身在 gdi.asm 動態載入）
BI_RGB              = 0
DIB_RGB_COLORS      = 0
SRCCOPY             = 00CC0020h
BK_TRANSPARENT      = 1
COLORONCOLOR        = 3
FW_BOLD             = 700
DEFAULT_CHARSET     = 1
OUT_DEFAULT_PRECIS  = 0
CLIP_DEFAULT_PRECIS = 0
DEFAULT_QUALITY     = 0
FIXED_PITCH         = 1
FF_MODERN           = 30h

; ---------------------------- kernel32 ---------------------------------------
GetModuleHandleA PROTO, lpModuleName:PTR BYTE
LoadLibraryA     PROTO, lpLibFileName:PTR BYTE
GetProcAddress   PROTO, hModule:DWORD, lpProcName:PTR BYTE
FreeLibrary      PROTO, hLibModule:DWORD

; ---------------------------- user32 -----------------------------------------
RegisterClassA   PROTO, lpWndClass:PTR WNDCLASS
CreateWindowExA  PROTO, dwExStyle:DWORD, lpClassName:PTR BYTE, lpWindowName:PTR BYTE, dwStyle:DWORD, cx_:DWORD, cy_:DWORD, nWidth:DWORD, nHeight:DWORD, hWndParent:DWORD, hMenu:DWORD, hInst:DWORD, lpParam:DWORD
ShowWindow       PROTO, hWnd:DWORD, nCmdShow:DWORD
UpdateWindow     PROTO, hWnd:DWORD
DestroyWindow    PROTO, hWnd:DWORD
AdjustWindowRect PROTO, lpRect:PTR RECT, dwStyle:DWORD, bMenu:DWORD
LoadCursorA      PROTO, hInst:DWORD, lpCursorName:DWORD
PeekMessageA     PROTO, lpMsg:PTR MSGStruct, hWnd:DWORD, wMsgFilterMin:DWORD, wMsgFilterMax:DWORD, wRemoveMsg:DWORD
TranslateMessage PROTO, lpMsg:PTR MSGStruct
DispatchMessageA PROTO, lpMsg:PTR MSGStruct
DefWindowProcA   PROTO, hWnd:DWORD, uMsg:DWORD, wParam:DWORD, lParam:DWORD
PostQuitMessage  PROTO, nExitCode:DWORD
ValidateRect     PROTO, hWnd:DWORD, lpRect:DWORD
GetDC            PROTO, hWnd:DWORD
ReleaseDC        PROTO, hWnd:DWORD, hDC:DWORD
GetAsyncKeyState PROTO, vKey:DWORD
