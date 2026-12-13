; =============================================================================
;  raycaster.inc  --  全專案共用的「介面合約」
; -----------------------------------------------------------------------------
;  每個 .asm 檔第一行都 INCLUDE 這個檔案。內容：
;    [1] 組譯環境設定
;    [2] 常數（畫面、地圖、格子種類、貼圖、顏色…）
;    [3] 全域變數宣告（EXTERNDEF；實際定義在 data.asm）
;    [4] 各模組對外公開的副程式（PROTO）
;
;  修改規則：這個檔案是四個人共用的介面，要改之前先在群組說一聲，
;            改完通知大家重新 pull，避免介面對不上。
;
;  呼叫慣例（全組共同遵守）：
;    - 一律 stdcall（.MODEL flat, stdcall），用 INVOKE 呼叫
;    - EAX、ECX、EDX 可以隨便用（呼叫者不能指望它們被保留）
;    - EBX、ESI、EDI、EBP 若有用到，必須用 USES 保留
;    - 回傳值放在 EAX
;    - 副程式結束時，x87 FPU 堆疊必須是空的（推了幾個就要彈幾個）
; =============================================================================

; ============================================================================
; [1] 組譯環境
; ============================================================================
INCLUDE Irvine32.inc            ; 內含 SmallWin.inc：.386 / .MODEL flat, stdcall
INCLUDE win32.inc               ; Irvine32 沒有的 Win32 宣告
.387                            ; 啟用 x87 FPU 指令（FLD、FMUL、FSIN…）

; ============================================================================
; [2] 常數
; ============================================================================
; --- 畫面 ---
SCREEN_W        EQU 320                 ; 內部算圖解析度（像素緩衝區大小）
SCREEN_H        EQU 200
SCREEN_PIXELS   EQU SCREEN_W * SCREEN_H
SCALE           EQU 3                   ; 放大倍率
WIN_W           EQU SCREEN_W * SCALE    ; 視窗畫面區 960 x 600
WIN_H           EQU SCREEN_H * SCALE
FRAME_MS        EQU 15                  ; 每幀至少 15 ms（約 64 FPS）
                                        ; 不能用 16：GetTickCount 精度約 15.6 ms，量到的值只有
                                        ; 0、15、16、31…，用 16 會常常多等一輪，掉到 40 FPS

; --- 地圖 ---
MAP_W           EQU 16
MAP_H           EQU 16

; 格子種類（g_map 裡每個 BYTE 的值）
CELL_EMPTY      EQU 0                   ; 空地
CELL_BRICK      EQU 1                   ; 紅磚牆
CELL_STONE      EQU 2                   ; 石牆
CELL_DOOR       EQU 3                   ; 門（有鑰匙才能開）
CELL_EXIT       EQU 4                   ; 出口
CELL_KEY        EQU 5                   ; 鑰匙方塊
CELL_MAX        EQU 5

; --- 貼圖 ---
TEX_SIZE        EQU 64                  ; 64 x 64
TEX_SHIFT       EQU 6                   ; 2^6 = 64，用 SHL/SHR 代替乘除
TEX_MASK        EQU TEX_SIZE - 1
TEX_PIXELS      EQU TEX_SIZE * TEX_SIZE
NUM_TEX         EQU 6                   ; 第 (格子種類 - 1) 張貼圖；[extra] 第 6 張是怪物
TEX_MONSTER     EQU 5                   ; [extra] 怪物貼圖的編號（不是地圖格子，只給 RenderMonster 用）

; --- 走路晃動 ---
BOB_STEPS       EQU 32                  ; 一個晃動週期幾步
BOB_AMP         EQU 4                   ; 晃動幅度（像素）

; --- 顏色（像素緩衝區格式 00RRGGBBh） ---
FOG_COLOR       EQU 01A2238h            ; 霧：深藍灰
FOG_MAX         EQU 230                 ; 霧的最大權重（0~256）
CEIL_COLOR      EQU 02E2A3Ah            ; 天花板
FLOOR_COLOR     EQU 04A4034h            ; 地板
COLOR_MAGENTA   EQU 0FF00FFh            ; 「出錯了」的顏色，看到它就知道哪裡沒寫好
                                        ; [extra] 在怪物貼圖裡代表「透明」，RenderMonster 會跳過
COLOR_EYE       EQU 0FF2A20h            ; [extra] 怪物紅眼：RenderMonster 不對這個顏色加霧（發光效果）

; --- HUD 文字顏色（GDI 的 COLORREF 格式是 00BBGGRRh，跟像素緩衝區相反！）---
HUD_BLACK       EQU 0000000h
HUD_WHITE       EQU 0FFFFFFh
HUD_LIGHT       EQU 0E6E6E6h            ; RGB(230,230,230)
HUD_GOLD        EQU 000D7FFh            ; RGB(255,215,0)
HUD_DEBUG       EQU 096FF96h            ; RGB(150,255,150)
HUD_WIN         EQU 090FF40h            ; RGB(64,255,144)

; --- 小地圖 ---
MM_CS           EQU 4                   ; 每格 4x4 像素
MM_OX           EQU 4                   ; 左上角位置
MM_OY           EQU 4

; --- 遊戲訊息顯示時間 ---
MSG_SHOW_MS     EQU 2000

; --- [extra] 遊戲流程狀態（g_gameState 的值）---
STATE_TITLE     EQU 0                   ; 開場畫面（鏡頭自動旋轉，按 Enter 開始）
STATE_PLAY      EQU 1                   ; 遊戲中（包含過關畫面，用 g_won 區分）
STATE_PAUSE     EQU 2                   ; 暫停（按 P 切換，計時停止）

; --- [extra] 音效編號（Sound_Play 的參數）---
SND_KEY         EQU 0                   ; 撿到鑰匙
SND_DOOR        EQU 1                   ; 開門
SND_WIN         EQU 2                   ; 過關
SND_PAUSE       EQU 3                   ; 暫停
SND_RESUME      EQU 4                   ; 繼續
SND_FLASH       EQU 5                   ; [extra] 閃光燈
SND_CAUGHT      EQU 6                   ; [extra] 被怪物抓到

; --- [extra] 怪物與閃光燈 ---
FRAMES_PER_SEC  EQU 64                  ; 主迴圈約 64 FPS（FRAME_MS = 15），計時器用「幀數」計算
FLASH_CD_FRAMES EQU 5 * FRAMES_PER_SEC  ; 閃光燈冷卻 5 秒
STUN_FRAMES     EQU 3 * FRAMES_PER_SEC  ; 怪物被閃到後定身 3 秒
INVULN_FRAMES   EQU 2 * FRAMES_PER_SEC  ; 被抓後無敵 2 秒（避免連續被抓）

; ============================================================================
; [3] 全域變數（定義在 data.asm / level.asm）
; ============================================================================
; --- 像素緩衝區：SCREEN_W * SCREEN_H 個 DWORD，格式 00RRGGBBh，由上往下 ---
;     第 (x, y) 個像素在 g_frame[(y * SCREEN_W + x) * 4]
EXTERNDEF g_frame:DWORD

; --- 地圖：MAP_W * MAP_H 個 BYTE，第 (x, y) 格在 g_map[y * MAP_W + x] ---
EXTERNDEF g_map:BYTE                    ; 執行中的地圖（撿鑰匙、開門會改它）
EXTERNDEF g_level:BYTE                  ; 原始關卡（ASCII '0'~'5'，InitGame 會複製）

; --- 玩家（REAL8 = C++ 的 double） ---
EXTERNDEF g_posX:REAL8                  ; 位置（單位：格）
EXTERNDEF g_posY:REAL8
EXTERNDEF g_dirX:REAL8                  ; 面向（單位向量）
EXTERNDEF g_dirY:REAL8
EXTERNDEF g_planeX:REAL8                ; 相機平面（與 dir 垂直，長度 0.66）
EXTERNDEF g_planeY:REAL8

; --- 遊戲狀態（DWORD；布林值用 0 / 1） ---
EXTERNDEF g_hasKey:DWORD
EXTERNDEF g_won:DWORD
EXTERNDEF g_showDebug:DWORD
EXTERNDEF g_startTick:DWORD             ; 開始時間（GetTickCount）
EXTERNDEF g_endTick:DWORD               ; 過關時間
EXTERNDEF g_msgPtr:DWORD                ; 目前畫面訊息字串的位址（0 = 沒有）
EXTERNDEF g_msgTick:DWORD               ; 訊息出現的時間
EXTERNDEF g_fps:DWORD

; --- 效果 ---
EXTERNDEF g_horizon:SDWORD              ; 地平線 y（會隨走路晃動）
EXTERNDEF g_bobIndex:DWORD              ; 晃動表目前位置 0 ~ BOB_STEPS-1
EXTERNDEF g_flashColor:DWORD            ; 閃光顏色（00RRGGBBh）
EXTERNDEF g_flashFrames:DWORD           ; 閃光剩幾幀
EXTERNDEF g_flashTotal:DWORD            ; 閃光總共幾幀

; --- 預先算好的表格（InitTables 填入） ---
EXTERNDEF g_tex:DWORD                   ; NUM_TEX 張 64x64 貼圖，第 t 張第 (u,v) 像素在
                                        ;   g_tex[(t * TEX_PIXELS + v * TEX_SIZE + u) * 4]
EXTERNDEF g_vignette:WORD               ; 每個像素的暗角亮度 0~256
EXTERNDEF g_bobTable:SDWORD             ; 晃動量（像素，可正可負）

; --- RenderWalls 每一欄光線打到牆的座標，給小地圖畫光線用 ---
;     存成「格 x 256」的整數（8.8 定點數），例如 3.5 格 = 896
EXTERNDEF g_hitX:SDWORD
EXTERNDEF g_hitY:SDWORD

; --- [extra] 包裝功能 ---
EXTERNDEF g_gameState:DWORD             ; STATE_TITLE / STATE_PLAY / STATE_PAUSE
EXTERNDEF g_pauseTick:DWORD             ; 按下暫停的時間（HUD 暫停時用它凍結計時）
EXTERNDEF g_fxTextures:DWORD            ; 展示開關：1 = 貼圖，0 = 單色牆（按 1）
EXTERNDEF g_fxFog:DWORD                 ; 展示開關：1 = 霧，0 = 無霧（按 2）
EXTERNDEF g_fxVignette:DWORD            ; 展示開關：1 = 暗角，0 = 無暗角（按 3）
EXTERNDEF g_bestTime:DWORD              ; 最佳紀錄（毫秒，0 = 還沒有紀錄）
EXTERNDEF g_newRecord:DWORD             ; 這次過關是否破紀錄（1 / 0）

; --- [extra] 怪物（黑武士）與閃光燈 ---
EXTERNDEF g_zBuffer:REAL8               ; 每一欄牆的垂直距離 perpDist（RenderWalls 寫入，RenderMonster 判斷遮擋）
EXTERNDEF g_monX:REAL8                  ; 怪物位置（單位：格）
EXTERNDEF g_monY:REAL8
EXTERNDEF g_monStun:DWORD               ; 定身剩幾幀（0 = 可以行動）
EXTERNDEF g_monChasing:DWORD            ; 1 = 追蹤玩家中，0 = 巡邏中（小地圖用來換顏色）
EXTERNDEF g_flashCD:DWORD               ; 閃光燈冷卻剩幾幀（0 = 可以使用）
EXTERNDEF g_invuln:DWORD                ; 玩家無敵剩幾幀（被抓後）

; --- [extra] 關卡的怪物與封路資料（定義在 level.asm）---
EXTERNDEF g_monSpawnX:REAL8             ; 怪物出生點
EXTERNDEF g_monSpawnY:REAL8
EXTERNDEF g_patrolCells:BYTE            ; 巡邏點 (x, y) 清單，每點 2 bytes
PATROL_COUNT    EQU 4
EXTERNDEF g_sealCells:BYTE              ; 拿到鑰匙時要封住的格子 (x, y) 清單，每格 2 bytes
SEAL_COUNT      EQU 2

; ============================================================================
; [4] 各模組公開的副程式
; ============================================================================

; ---------- main.asm（平台）----------
WndProc         PROTO, hWnd:DWORD, uMsg:DWORD, wParam:DWORD, lParam:DWORD

; ---------- gdi.asm（平台）----------
Gdi_Load        PROTO                   ; 動態載入 gdi32.dll；EAX = 1 成功 / 0 失敗
Gfx_Init        PROTO, hWnd:DWORD       ; 建立雙緩衝 DC、字型
Gfx_Shutdown    PROTO                   ; 釋放 GDI 資源
Gfx_Present     PROTO, hWnd:DWORD       ; g_frame 放大貼到視窗 + 畫 HUD
IsKeyDown       PROTO, vk:DWORD         ; EAX = 1 按住中 / 0 沒按

; ---------- draw.asm（繪圖工具）----------
Draw_Pixel      PROTO, px:SDWORD, py:SDWORD, color:DWORD
Draw_FillRect   PROTO, rx:SDWORD, ry:SDWORD, rw:SDWORD, rh:SDWORD, color:DWORD
Draw_Line       PROTO, x0:SDWORD, y0:SDWORD, x1:SDWORD, y1:SDWORD, color:DWORD
ColorShade      PROTO, color:DWORD, f:DWORD             ; EAX = color * f / 256（f = 0~256）
ColorMix        PROTO, c1:DWORD, c2:DWORD, w:DWORD      ; EAX = c1、c2 混合（w=0 全 c1，w=256 全 c2）

; ---------- game.asm（遊戲邏輯）----------
InitGame        PROTO                   ; 載入關卡、重設玩家與狀態（開始 / 按 R）
UpdateGame      PROTO                   ; 每幀：讀鍵盤、移動、互動、更新效果狀態
IsWalkable      PROTO, cellX:SDWORD, cellY:SDWORD       ; [extra] 改為公開（怪物也要用）：EAX = 1 可走 / 0 不行
SetMessage      PROTO, pText:DWORD      ; 顯示一則畫面訊息（約 2 秒）
FlashScreen     PROTO, color:DWORD, frames:DWORD        ; 觸發畫面閃光

; ---------- render.asm（3D 算圖）----------
RenderBackground PROTO                  ; 天花板、地板（含霧）
RenderWalls     PROTO                   ; Raycasting：畫出所有牆，並填 g_hitX / g_hitY

; ---------- textures.asm（表格產生）----------
InitTables      PROTO                   ; 產生貼圖、暗角表、晃動表（啟動時一次）
Hash            PROTO, hx:SDWORD, hy:SDWORD, hseed:SDWORD   ; 整數雜湊，EAX = 結果

; ---------- effects.asm（後製與小地圖）----------
PostProcess     PROTO                   ; 暗角 + 閃光
RenderMinimap   PROTO                   ; 左上角小地圖

; ---------- [extra] ui.asm（開場畫面、暫停、展示開關）----------
Ui_Init         PROTO                   ; 進入開場畫面（啟動時呼叫一次）
Ui_Update       PROTO                   ; 每幀：EAX = 1 要執行 UpdateGame；0 不要（開場 / 暫停）
Ui_OnKey        PROTO, vk:DWORD, keyFlags:DWORD         ; WM_KEYDOWN 的按鍵處理
Ui_DimScreen    PROTO                   ; 開場 / 暫停時把畫面變暗一半

; ---------- [extra] record.asm（最佳紀錄存檔）----------
Record_Load     PROTO                   ; 從 best_time.dat 讀入 g_bestTime（啟動時一次）
Record_Submit   PROTO                   ; 過關時呼叫：比較、更新 g_bestTime / g_newRecord、存檔

; ---------- [extra] sound.asm（音效）----------
Sound_Init      PROTO                   ; 動態載入 winmm.dll、組出音效檔路徑（失敗就靜音，不影響遊戲）
Sound_Play      PROTO, soundId:DWORD    ; 非同步播放 SND_KEY / SND_DOOR / SND_WIN / SND_PAUSE / SND_RESUME

; ---------- [extra] monster.asm（黑武士：AI、閃光燈、繪製）----------
Monster_Init    PROTO                   ; 重設怪物、定身、閃光燈冷卻、無敵（InitGame 呼叫）
Monster_Update  PROTO                   ; 每幀：閃光燈、巡邏 / 追蹤（BFS）、被抓判定
RenderMonster   PROTO                   ; 把怪物畫成面向鏡頭的 sprite（在 RenderWalls 之後）
Monster_Retarget PROTO                  ; 目標改成怪物目前所在格（擊退、通道塌陷後呼叫）
PointCell       PROTO, pX:DWORD, pY:DWORD               ; pX、pY 指向 REAL8 座標：EAX = (int)X、EDX = (int)Y
