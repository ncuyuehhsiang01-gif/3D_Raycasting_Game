TITLE sound.asm - sound effects via winmm PlaySoundA
; =============================================================================
;  sound.asm  --  [extra] 音效：撿鑰匙、開門、過關、暫停、繼續
; -----------------------------------------------------------------------------
;  負責人：（A 平台與整合）
;
;  做法和 gdi.asm 相同：課程工具沒有 winmm.lib，所以執行時用
;  LoadLibraryA("winmm.dll") + GetProcAddress("PlaySoundA") 動態取得函式。
;  載入失敗或找不到音效檔就保持靜音，遊戲照常進行。
;
;  音效檔：專案的 assets\sounds\*.wav（8-bit 風格，由 tools\gen_sounds.py 合成，無版權問題）
;  路徑用 GetModuleFileNameA 取得「exe 所在資料夾」再往上一層找：
;      <專案>\build\raycaster.exe  →  <專案>\build\..\assets\sounds\key.wav
;  所以不管從哪個資料夾執行（雙擊 exe 或 build.bat run）都找得到。
;
;  為什麼不用 Beep？Beep 會等聲音播完才返回，遊戲會卡住；
;  PlaySoundA 加上 SND_ASYNC 會在背景播放，立刻返回。
; =============================================================================
INCLUDE raycaster.inc

; kernel32（課程的 Kernel32.lib 有這個函式）
GetModuleFileNameA PROTO, hModule:DWORD, lpFilename:PTR BYTE, nSize:DWORD

; PlaySoundA(pszSound, hmod, fdwSound) 的型別與函式指標型別
T_PlaySoundA    TYPEDEF PROTO :DWORD, :DWORD, :DWORD
P_PlaySoundA    TYPEDEF PTR T_PlaySoundA

; PlaySoundA 的旗標（取名 PS_ 避免和遊戲的 SND_KEY 等音效編號混淆）
PS_ASYNC        = 00001h                ; 背景播放，立刻返回
PS_NODEFAULT    = 00002h                ; 找不到檔案就不出聲（不要播系統預設音）
PS_FILENAME     = 20000h                ; 第一個參數是檔案路徑

SOUND_COUNT     = 5                     ; SND_KEY ~ SND_RESUME
PATH_LEN        = 300                   ; 每個完整路徑的緩衝區大小

; ============================================================================
.data
szWinmm         BYTE "winmm.dll", 0
szPlaySoundA    BYTE "PlaySoundA", 0
pPlaySoundA     P_PlaySoundA 0          ; 0 = 沒有載入成功 → 靜音

szPathFormat    BYTE "%s..\assets\sounds\%s", 0     ; exe 資料夾 + ..\assets\sounds\ + 檔名

; 音效檔名（順序要和 raycaster.inc 的 SND_KEY ~ SND_RESUME 相同）
szWavKey        BYTE "key.wav", 0
szWavDoor       BYTE "door.wav", 0
szWavWin        BYTE "win.wav", 0
szWavPause      BYTE "pause.wav", 0
szWavResume     BYTE "resume.wav", 0
soundNames      DWORD OFFSET szWavKey, OFFSET szWavDoor, OFFSET szWavWin, OFFSET szWavPause, OFFSET szWavResume

exeDir          BYTE 260 DUP(0)                     ; exe 所在資料夾（結尾有反斜線）
soundPaths      BYTE SOUND_COUNT * PATH_LEN DUP(0)  ; 第 i 個音效的完整路徑在 soundPaths + i * PATH_LEN

szSoundOk       BYTE "[sound] winmm loaded, sounds from: ", 0
szSoundOff      BYTE "[sound] winmm.dll not available, sound disabled", 0Dh, 0Ah, 0

; ============================================================================
.code

;-----------------------------------------------------------------------------
Sound_Init PROC USES ebx esi edi
; 啟動時呼叫一次：載入 PlaySoundA，並組出每個音效檔的完整路徑
;-----------------------------------------------------------------------------
    INVOKE LoadLibraryA, ADDR szWinmm
    test eax, eax
    jz   NoSound
    INVOKE GetProcAddress, eax, ADDR szPlaySoundA
    test eax, eax
    jz   NoSound
    mov  DWORD PTR pPlaySoundA, eax

    ; ---- exe 的完整路徑，例如 D:\...\build\raycaster.exe ----
    INVOKE GetModuleFileNameA, NULL, ADDR exeDir, SIZEOF exeDir

    ; ---- 從後面往前找最後一個 '\'，把它後面的檔名切掉（保留 '\'）----
    mov  ecx, eax                       ; ecx = 路徑長度
FindSlash:
    dec  ecx
    js   PathReady                      ; 找不到 '\'（不太可能）：保持原樣
    cmp  exeDir[ecx], 5Ch               ; 5Ch = 反斜線字元
    jne  FindSlash
    mov  exeDir[ecx + 1], 0             ; 只留下資料夾部分（結尾保留反斜線）
PathReady:

    ; ---- 每個音效：soundPaths[i] = exeDir + ..\assets\sounds\ + 檔名 ----
    xor  esi, esi                       ; esi = 音效編號 i
    mov  edi, OFFSET soundPaths         ; edi -> 第 i 個路徑緩衝區
BuildPath:
    mov  ebx, soundNames[esi * 4]       ; ebx = 第 i 個檔名
    INVOKE wsprintf, edi, ADDR szPathFormat, ADDR exeDir, ebx
    add  edi, PATH_LEN
    inc  esi
    cmp  esi, SOUND_COUNT
    jl   BuildPath

    mov  edx, OFFSET szSoundOk          ; 主控台印出路徑，找不到聲音時方便檢查
    call WriteString
    mov  edx, OFFSET soundPaths
    call WriteString
    call Crlf
    ret

NoSound:
    mov  edx, OFFSET szSoundOff
    call WriteString
    ret
Sound_Init ENDP

;-----------------------------------------------------------------------------
Sound_Play PROC soundId:DWORD
; 在背景播放一個音效（soundId = SND_KEY ~ SND_RESUME）
; 新的音效會打斷還在播的舊音效。沒有載入成功或編號不對就什麼都不做。
;-----------------------------------------------------------------------------
    cmp  DWORD PTR pPlaySoundA, 0
    je   PlayDone
    mov  eax, soundId
    cmp  eax, SOUND_COUNT
    jae  PlayDone
    imul eax, eax, PATH_LEN
    add  eax, OFFSET soundPaths         ; eax = 這個音效的完整路徑
    INVOKE pPlaySoundA, eax, NULL, PS_FILENAME OR PS_ASYNC OR PS_NODEFAULT
PlayDone:
    ret
Sound_Play ENDP

END
