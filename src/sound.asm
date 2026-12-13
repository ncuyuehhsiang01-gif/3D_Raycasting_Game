TITLE sound.asm - low-latency sound effects via winmm waveOut
; =============================================================================
;  sound.asm  --  [extra] 音效：撿鑰匙（含塌陷聲）、開門、過關、暫停、繼續、閃光燈、被抓
; -----------------------------------------------------------------------------
;  負責人：（A 平台與整合）
;
;  ---- 為什麼不用 PlaySoundA？----
;    PlaySoundA 每播一次都要「開檔 → 解析 → 開啟音效裝置 → 播完關閉」，
;    開啟裝置這一步在 Windows 10/11 常要 100~300 ms，所以聽起來會延遲。
;
;  ---- 低延遲做法：直接使用 waveOut API ----
;    啟動時（Sound_Init）：
;      1. 動態載入 winmm.dll 的 waveOutOpen / PrepareHeader / Write / Reset
;         （課程工具沒有 winmm.lib，做法和 gdi.asm 相同）
;      2. waveOutOpen 開啟音效裝置，之後「一直開著」
;      3. 把每個 wav 檔整個讀進記憶體 soundPool，找到 PCM 資料（"data" 區塊），
;         填好 WAVEHDR 並 waveOutPrepareHeader
;    播放時（Sound_Play）：
;      waveOutReset（停掉正在播的）→ waveOutWrite（把記憶體裡的 PCM 直接送給裝置）
;    完全不用碰硬碟、不用重開裝置，所以延遲很低。
;
;  ---- 音效檔 ----
;    專案的 assets\sounds\*.wav，由 tools\gen_sounds.py 合成（8-bit 風格，無版權問題）
;    格式必須是 44100 Hz、16-bit、單聲道 PCM（和 waveOutOpen 開的格式一致）
;    路徑：用 GetModuleFileNameA 取得 exe 所在資料夾（build\），再往上一層找 assets\sounds 資料夾
;    任何一步失敗（沒有 winmm、裝置打不開、找不到檔案）都只是靜音，遊戲照常進行。
;  一次只播一個音效：新的音效會打斷正在播的。
; =============================================================================
INCLUDE raycaster.inc

; kernel32（課程的 Kernel32.lib 有這個函式）
GetModuleFileNameA PROTO, hModule:DWORD, lpFilename:PTR BYTE, nSize:DWORD

; ---- winmm 函式的型別與函式指標型別 ----
T_waveOutOpen           TYPEDEF PROTO :DWORD, :DWORD, :DWORD, :DWORD, :DWORD, :DWORD
T_waveOutPrepareHeader  TYPEDEF PROTO :DWORD, :DWORD, :DWORD
T_waveOutWrite          TYPEDEF PROTO :DWORD, :DWORD, :DWORD
T_waveOutReset          TYPEDEF PROTO :DWORD
P_waveOutOpen           TYPEDEF PTR T_waveOutOpen
P_waveOutPrepareHeader  TYPEDEF PTR T_waveOutPrepareHeader
P_waveOutWrite          TYPEDEF PTR T_waveOutWrite
P_waveOutReset          TYPEDEF PTR T_waveOutReset

; ---- WAVEFORMATEX：告訴裝置聲音的格式（18 bytes）----
WAVEFMT STRUCT
    wfFormatTag         WORD  ?         ; 1 = PCM
    wfChannels          WORD  ?
    wfSamplesPerSec     DWORD ?
    wfAvgBytesPerSec    DWORD ?
    wfBlockAlign        WORD  ?
    wfBitsPerSample     WORD  ?
    wfExtraSize         WORD  ?
WAVEFMT ENDS

; ---- WAVEHDR：一段要播放的聲音資料（32 bytes）----
WAVEHDR STRUCT
    whData              DWORD ?         ; PCM 資料的位址
    whLength            DWORD ?         ; PCM 資料的長度（bytes）
    whRecorded          DWORD ?
    whUser              DWORD ?
    whFlags             DWORD ?
    whLoops             DWORD ?
    whNext              DWORD ?
    whReserved          DWORD ?
WAVEHDR ENDS

WAVE_MAPPER     = 0FFFFFFFFh            ; 使用系統預設的音效裝置
CALLBACK_NULL   = 0
MMSYSERR_OK     = 0

SOUND_COUNT     = 7                     ; SND_KEY ~ SND_CAUGHT
POOL_SIZE       = 600000                ; 所有 wav 檔合計約 310 KB，預留空間
ID_RIFF         = 46464952h             ; "RIFF"（記憶體中由低到高是 R I F F）
ID_DATA         = 61746164h             ; "data"

; 這個檔案自己用的副程式
LoadSound       PROTO, soundId:DWORD

; ============================================================================
.data
szWinmm         BYTE "winmm.dll", 0
szWaveOutOpen   BYTE "waveOutOpen", 0
szWaveOutPrep   BYTE "waveOutPrepareHeader", 0
szWaveOutWrite  BYTE "waveOutWrite", 0
szWaveOutReset  BYTE "waveOutReset", 0

pWaveOutOpen    P_waveOutOpen 0
pWaveOutPrep    P_waveOutPrepareHeader 0
pWaveOutWrite   P_waveOutWrite 0
pWaveOutReset   P_waveOutReset 0

; 載入表：(函式名稱, 指標變數)，和 gdi.asm 的 gdiTable 相同寫法
winmmTable LABEL DWORD
    DWORD OFFSET szWaveOutOpen,  OFFSET pWaveOutOpen
    DWORD OFFSET szWaveOutPrep,  OFFSET pWaveOutPrep
    DWORD OFFSET szWaveOutWrite, OFFSET pWaveOutWrite
    DWORD OFFSET szWaveOutReset, OFFSET pWaveOutReset
WINMM_COUNT = ($ - winmmTable) / 8

; 44100 Hz、單聲道、16-bit：每秒 88200 bytes，每個取樣 2 bytes
waveFormat      WAVEFMT <1, 1, 44100, 88200, 2, 16, 0>
hWaveOut        DWORD 0
soundReady      DWORD 0                 ; 1 = 裝置已開啟，可以播放

; 音效檔名（順序要和 raycaster.inc 的 SND_KEY ~ SND_CAUGHT 相同）
szWavKey        BYTE "key.wav", 0
szWavDoor       BYTE "door.wav", 0
szWavWin        BYTE "win.wav", 0
szWavPause      BYTE "pause.wav", 0
szWavResume     BYTE "resume.wav", 0
szWavFlash      BYTE "flash.wav", 0
szWavCaught     BYTE "caught.wav", 0
soundNames      DWORD OFFSET szWavKey, OFFSET szWavDoor, OFFSET szWavWin, OFFSET szWavPause
                DWORD OFFSET szWavResume, OFFSET szWavFlash, OFFSET szWavCaught

szPathFormat    BYTE "%s..\assets\sounds\%s", 0     ; exe 資料夾 + ..\assets\sounds\ + 檔名
exeDir          BYTE 260 DUP(0)                     ; exe 所在資料夾（結尾有反斜線）
pathBuf         BYTE 320 DUP(0)                     ; 目前要載入的檔案完整路徑

soundHdrs       WAVEHDR SOUND_COUNT DUP(<0, 0, 0, 0, 0, 0, 0, 0>)
poolUsed        DWORD 0

szSoundOk       BYTE "[sound] waveOut ready, sounds from: ", 0
szSoundOff      BYTE "[sound] winmm / waveOut not available, sound disabled", 0Dh, 0Ah, 0
szSoundMiss     BYTE "[sound] cannot load: ", 0

.data?
soundPool       BYTE POOL_SIZE DUP(?)               ; 所有 wav 檔讀進來放這裡

; ============================================================================
.code

;-----------------------------------------------------------------------------
Sound_Init PROC USES ebx esi
; 啟動時呼叫一次：載入 winmm、開啟音效裝置、把所有音效讀進記憶體
;-----------------------------------------------------------------------------
    mov  soundReady, 0

    ; ---- 1. 動態載入 winmm.dll 的 4 個函式 ----
    INVOKE LoadLibraryA, ADDR szWinmm
    test eax, eax
    jz   NoSound
    mov  ebx, eax                       ; ebx = winmm 的 handle
    mov  esi, OFFSET winmmTable
    mov  ecx, WINMM_COUNT
NextFunc:
    push ecx                            ; GetProcAddress 會改 ECX，先存起來
    INVOKE GetProcAddress, ebx, DWORD PTR [esi]
    pop  ecx
    test eax, eax
    jz   NoSound
    mov  edx, [esi + 4]                 ; edx = 指標變數的位址
    mov  [edx], eax
    add  esi, 8
    dec  ecx
    jnz  NextFunc

    ; ---- 2. 開啟音效裝置，之後一直開著 ----
    INVOKE pWaveOutOpen, ADDR hWaveOut, WAVE_MAPPER, ADDR waveFormat, 0, 0, CALLBACK_NULL
    cmp  eax, MMSYSERR_OK
    jne  NoSound

    ; ---- 3. exe 所在資料夾：完整路徑切掉最後一個反斜線後面的檔名 ----
    INVOKE GetModuleFileNameA, NULL, ADDR exeDir, SIZEOF exeDir
    mov  ecx, eax                       ; ecx = 路徑長度
FindSlash:
    dec  ecx
    js   PathReady                      ; 找不到反斜線（不太可能）：保持原樣
    cmp  exeDir[ecx], 5Ch               ; 5Ch = 反斜線字元
    jne  FindSlash
    mov  exeDir[ecx + 1], 0             ; 只留下資料夾部分（結尾保留反斜線）
PathReady:

    ; ---- 4. 每個音效讀進記憶體並準備好 ----
    mov  poolUsed, 0
    xor  ebx, ebx
LoadNext:
    INVOKE LoadSound, ebx
    inc  ebx
    cmp  ebx, SOUND_COUNT
    jl   LoadNext

    mov  soundReady, 1
    mov  edx, OFFSET szSoundOk          ; 主控台印出路徑，找不到聲音時方便檢查
    call WriteString
    mov  edx, OFFSET exeDir
    call WriteString
    call Crlf
    ret

NoSound:
    mov  edx, OFFSET szSoundOff
    call WriteString
    ret
Sound_Init ENDP

;-----------------------------------------------------------------------------
LoadSound PROC USES ebx esi edi, soundId:DWORD
; 讀入一個 wav 檔到 soundPool，找到 PCM 資料，填好並準備第 soundId 個 WAVEHDR。
; 失敗時 WAVEHDR 的長度維持 0，Sound_Play 就不會播它。
;-----------------------------------------------------------------------------
    LOCAL hSndFile:DWORD, fileStart:DWORD, fileEnd:DWORD

    ; ---- 組出完整路徑 ----
    mov  eax, soundId
    mov  eax, soundNames[eax * 4]
    INVOKE wsprintf, ADDR pathBuf, ADDR szPathFormat, ADDR exeDir, eax

    ; ---- 整個檔案讀進 soundPool 剩下的空間 ----
    mov  edx, OFFSET pathBuf
    call OpenInputFile
    cmp  eax, INVALID_HANDLE_VALUE
    je   LoadFail
    mov  hSndFile, eax

    mov  edx, OFFSET soundPool
    add  edx, poolUsed
    mov  fileStart, edx
    mov  ecx, POOL_SIZE
    sub  ecx, poolUsed                  ; 最多讀這麼多
    mov  eax, hSndFile
    call ReadFromFile                   ; EAX = 實際讀到的 bytes
    mov  ebx, eax
    mov  eax, hSndFile
    call CloseFile

    mov  esi, fileStart                 ; esi -> 檔案開頭
    mov  eax, esi
    add  eax, ebx
    mov  fileEnd, eax
    add  ebx, 3                         ; 下一個檔案從 4 的倍數開始放
    and  ebx, NOT 3
    add  poolUsed, ebx

    ; ---- 檢查 "RIFF" ----
    mov  eax, fileEnd
    sub  eax, esi
    cmp  eax, 12
    jb   LoadFail
    cmp  DWORD PTR [esi], ID_RIFF
    jne  LoadFail

    ; ---- 從第 12 byte 開始，一個一個區塊找 "data"（區塊 = 4 bytes 名稱 + 4 bytes 長度 + 內容）----
    add  esi, 12
FindChunk:
    mov  eax, fileEnd
    sub  eax, esi
    cmp  eax, 8
    jb   LoadFail                       ; 沒有找到 data 區塊
    mov  ecx, [esi + 4]                 ; ecx = 區塊長度
    cmp  DWORD PTR [esi], ID_DATA
    je   FoundData
    add  ecx, 1                         ; 區塊長度是奇數時後面補 1 byte
    and  ecx, NOT 1
    lea  esi, [esi + ecx + 8]           ; 跳到下一個區塊
    jmp  FindChunk

FoundData:
    lea  edi, [esi + 8]                 ; edi -> PCM 資料
    mov  eax, fileEnd
    sub  eax, edi                       ; 檔案裡實際剩下的 bytes
    cmp  ecx, eax
    jbe  LengthOk
    mov  ecx, eax                       ; 區塊長度不可以超過檔案結尾
LengthOk:
    ; ---- 填 WAVEHDR 並 waveOutPrepareHeader ----
    mov  eax, soundId
    imul eax, eax, SIZEOF WAVEHDR
    add  eax, OFFSET soundHdrs          ; eax -> 這個音效的 WAVEHDR
    mov  (WAVEHDR PTR [eax]).whData, edi
    mov  (WAVEHDR PTR [eax]).whLength, ecx
    INVOKE pWaveOutPrep, hWaveOut, eax, SIZEOF WAVEHDR
    ret

LoadFail:
    mov  edx, OFFSET szSoundMiss
    call WriteString
    mov  edx, OFFSET pathBuf
    call WriteString
    call Crlf
    ret
LoadSound ENDP

;-----------------------------------------------------------------------------
Sound_Play PROC soundId:DWORD
; 播放一個音效（soundId = SND_KEY ~ SND_CAUGHT），立刻返回，聲音在背景播放
;-----------------------------------------------------------------------------
    cmp  soundReady, 0
    je   PlayDone
    mov  eax, soundId
    cmp  eax, SOUND_COUNT
    jae  PlayDone
    imul eax, eax, SIZEOF WAVEHDR
    add  eax, OFFSET soundHdrs          ; eax -> 這個音效的 WAVEHDR
    cmp  (WAVEHDR PTR [eax]).whLength, 0
    je   PlayDone                       ; 沒有載入成功

    push eax                            ; waveOutReset 會改 EAX，先存起來
    INVOKE pWaveOutReset, hWaveOut      ; 停掉正在播的音效（它的 WAVEHDR 會標記為完成）
    pop  eax
    INVOKE pWaveOutWrite, hWaveOut, eax, SIZEOF WAVEHDR
PlayDone:
    ret
Sound_Play ENDP

END
