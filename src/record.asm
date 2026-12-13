TITLE record.asm - best time: load and save to file
; =============================================================================
;  record.asm  --  [extra] 最佳紀錄：讀檔、比較、存檔
; -----------------------------------------------------------------------------
;  負責人：（A 平台與整合）
;
;  檔案：best_time.dat（放在執行時的工作資料夾；用 build.bat run 執行時是專案根目錄）
;  格式：4 bytes，一個 DWORD = 最佳過關時間（毫秒）。檔案不存在 → 還沒有紀錄。
;
;  使用 Irvine32 的檔案函式（暫存器傳參數）：
;    OpenInputFile     EDX = 檔名                         → EAX = handle（失敗 = INVALID_HANDLE_VALUE）
;    CreateOutputFile  EDX = 檔名                         → EAX = handle（已存在會覆蓋）
;    ReadFromFile      EAX = handle、EDX = 緩衝區、ECX = 位元組數 → EAX = 實際讀到幾個位元組
;    WriteToFile       EAX = handle、EDX = 緩衝區、ECX = 位元組數 → EAX = 實際寫入幾個位元組
;    CloseFile         EAX = handle
; =============================================================================
INCLUDE raycaster.inc

; 這個檔案自己用的副程式
SaveRecord  PROTO

; ============================================================================
.data
szRecordFile    BYTE "best_time.dat", 0
recBuffer       DWORD 0                 ; 讀寫檔案用的 4 bytes 緩衝區
szLoaded        BYTE "[record] best time loaded (ms): ", 0
szNoRecord      BYTE "[record] no best time yet", 0Dh, 0Ah, 0
szSaved         BYTE "[record] new best time saved (ms): ", 0

; ============================================================================
.code

;-----------------------------------------------------------------------------
Record_Load PROC USES ebx esi
; 啟動時呼叫一次：讀取 best_time.dat 到 g_bestTime（讀不到就是 0 = 沒有紀錄）
;-----------------------------------------------------------------------------
    mov  g_bestTime, 0

    mov  edx, OFFSET szRecordFile
    call OpenInputFile
    cmp  eax, INVALID_HANDLE_VALUE
    je   NoRecord
    mov  ebx, eax                       ; ebx = handle

    mov  eax, ebx
    mov  edx, OFFSET recBuffer
    mov  ecx, 4
    call ReadFromFile
    mov  esi, eax                       ; esi = 讀到幾個位元組

    mov  eax, ebx
    call CloseFile

    cmp  esi, 4                         ; 檔案太短或壞掉：當成沒有紀錄
    jne  NoRecord
    mov  eax, recBuffer
    mov  g_bestTime, eax

    mov  edx, OFFSET szLoaded           ; 主控台：[record] best time loaded (ms): 12345
    call WriteString
    mov  eax, g_bestTime
    call WriteDec
    call Crlf
    ret

NoRecord:
    mov  edx, OFFSET szNoRecord
    call WriteString
    ret
Record_Load ENDP

;-----------------------------------------------------------------------------
Record_Submit PROC
; 過關時呼叫（game.asm 的 Interact，已設定好 g_endTick 之後）
; 這次時間比紀錄快（或還沒有紀錄）→ 更新 g_bestTime、g_newRecord = 1、存檔
;-----------------------------------------------------------------------------
    mov  g_newRecord, 0
    mov  eax, g_endTick
    sub  eax, g_startTick               ; eax = 這次的過關時間（毫秒）
    mov  edx, g_bestTime

    .IF (edx == 0) || (eax < edx)
        mov  g_bestTime, eax
        mov  g_newRecord, 1
        INVOKE SaveRecord
    .ENDIF
    ret
Record_Submit ENDP

;-----------------------------------------------------------------------------
SaveRecord PROC USES ebx
; 把 g_bestTime 寫進 best_time.dat（覆蓋舊檔）。寫不進去就算了，不影響遊戲。
;-----------------------------------------------------------------------------
    mov  edx, OFFSET szRecordFile
    call CreateOutputFile
    cmp  eax, INVALID_HANDLE_VALUE
    je   SaveDone
    mov  ebx, eax                       ; ebx = handle

    mov  eax, g_bestTime
    mov  recBuffer, eax
    mov  eax, ebx
    mov  edx, OFFSET recBuffer
    mov  ecx, 4
    call WriteToFile

    mov  eax, ebx
    call CloseFile

    mov  edx, OFFSET szSaved
    call WriteString
    mov  eax, g_bestTime
    call WriteDec
    call Crlf
SaveDone:
    ret
SaveRecord ENDP

END
