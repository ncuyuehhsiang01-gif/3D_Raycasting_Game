TITLE data.asm - global variables
; =============================================================================
;  所有模組共用的全域變數都「定義」在這裡；宣告（EXTERNDEF）在 raycaster.inc。
;  要新增共用變數：兩邊都要加。
;  只有自己模組用的變數，請定義在自己的 .asm 檔裡，不要放這裡。
; =============================================================================
INCLUDE raycaster.inc

; ============================================================================
;  有初始值的變數
; ============================================================================
.data

; --- 玩家（InitGame 會重新設定，這裡只是預設值）---
g_posX          REAL8 1.5
g_posY          REAL8 1.5
g_dirX          REAL8 1.0
g_dirY          REAL8 0.0
g_planeX        REAL8 0.0
g_planeY        REAL8 0.66

; --- 遊戲狀態 ---
g_hasKey        DWORD 0
g_won           DWORD 0
g_showDebug     DWORD 1
g_startTick     DWORD 0
g_endTick       DWORD 0
g_msgPtr        DWORD 0
g_msgTick       DWORD 0
g_fps           DWORD 0

; --- 效果 ---
g_horizon       SDWORD SCREEN_H / 2
g_bobIndex      DWORD 0
g_flashColor    DWORD 0
g_flashFrames   DWORD 0
g_flashTotal    DWORD 1

; --- [extra] 包裝功能 ---
g_gameState     DWORD STATE_TITLE       ; 一開始是開場畫面
g_pauseTick     DWORD 0
g_fxTextures    DWORD 1                 ; 展示開關預設全開
g_fxFog         DWORD 1
g_fxVignette    DWORD 1
g_bestTime      DWORD 0
g_newRecord     DWORD 0

; --- [extra] 怪物與閃光燈（Monster_Init 會重設）---
g_monX          REAL8 12.5
g_monY          REAL8 5.5
g_monStun       DWORD 0
g_monChasing    DWORD 0
g_flashCD       DWORD 0
g_invuln        DWORD 0

; ============================================================================
;  沒有初始值的大陣列（放在 .data? 不會讓 .exe 變大）
; ============================================================================
.data?

ALIGN 4
g_frame         DWORD SCREEN_PIXELS DUP(?)              ; 像素緩衝區 250 KB
g_tex           DWORD NUM_TEX * TEX_PIXELS DUP(?)       ; 貼圖 80 KB
g_vignette      WORD  SCREEN_PIXELS DUP(?)              ; 暗角表 125 KB
g_bobTable      SDWORD BOB_STEPS DUP(?)                 ; 晃動表
g_hitX          SDWORD SCREEN_W DUP(?)                  ; 光線撞擊點（格 x 256）
g_hitY          SDWORD SCREEN_W DUP(?)
g_map           BYTE  MAP_W * MAP_H DUP(?)              ; 執行中的地圖
ALIGN 4
g_zBuffer       REAL8 SCREEN_W DUP(?)                   ; [extra] 每一欄牆的距離（給怪物判斷遮擋）

END
