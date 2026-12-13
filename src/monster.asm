TITLE monster.asm - the black samurai: AI, flashlight, billboard sprite
; =============================================================================
;  monster.asm  --  [extra] 怪物「黑武士」：巡邏 / 追蹤 AI、閃光燈、被抓、sprite 繪製
; -----------------------------------------------------------------------------
;  負責人：（A 平台與整合）
;
;  ---- AI：以格子為單位移動，用 BFS 找路 ----
;    怪物每走到一格的中心，就決定下一格要去哪：
;      1. 選目標：玩家距離 < 4.5 格 → 追蹤（目標 = 玩家所在格）
;                 否則 → 巡邏（目標 = g_patrolCells 的下一個巡邏點，繞中央石室一圈）
;      2. 從「目標格」跑一次 BFS（廣度優先搜尋），算出每一格到目標的步數
;      3. 往四個鄰居中「步數最小」的那一格走
;    因為 BFS 只走 CELL_EMPTY 的格子，所以怪物會繞過牆角、不會卡住，
;    門沒開的時候也進不去中央石室。
;    和玩家在同一格時，直接朝玩家的座標移動（同一格內不會有牆）。
;
;  ---- 閃光燈（Space）----
;    冷卻 5 秒。怪物在畫面上看得到（RenderMonster 算出 monVisible：在鏡頭前方、
;    中心那一欄沒有被牆擋住）而且距離 < 4.0 格時：
;      怪物往後退 1.75 格（每 0.05 格檢查一次 IsWalkable，碰到牆就停）並定身 3 秒
;
;  ---- 被抓 ----
;    怪物沒有定身、玩家沒有無敵、距離 < 0.5 格 → 紅光、玩家傳送回起點、無敵 2 秒，
;    怪物回到出生點（避免在起點附近連續被抓）
;
;  ---- 繪製（billboard sprite）----
;    把怪物相對玩家的位置，乘上「相機矩陣 [plane dir] 的反矩陣」轉成相機座標：
;        transX = 左右偏移，transY = 深度（往前的距離，和牆的 perpDist 同一種距離）
;    螢幕 x = 160 * (1 + transX / transY)，高度 = 200 / transY（和牆一樣的公式）
;    每一欄只在 transY < g_zBuffer[x]（怪物比牆近）時才畫 → 不會穿牆
;    貼圖的 COLOR_MAGENTA 是透明色；COLOR_EYE（紅眼）不加霧，遠處也看得到
;
;  計時器全部以「幀數」計算（約 64 FPS），暫停時不會倒數。
; =============================================================================
INCLUDE raycaster.inc

; 這個檔案自己用的副程式
UpdateMonDist   PROTO
MoveMonster     PROTO
ChooseNextCell  PROTO
BfsFrom         PROTO, goalIdx:DWORD
StepAxis        PROTO, pPos:DWORD, pTgt:DWORD, pSpeed:DWORD
UseFlashlight   PROTO
KnockBack       PROTO
CaughtPlayer    PROTO

KNOCK_STEPS     = 35                    ; 擊退 35 步 x 0.05 格 = 1.75 格

; ============================================================================
.data
; --- 可調整的數值 ---
cSpeedPatrol    REAL8 0.03              ; 巡邏速度（格 / 幀），玩家是 0.06
cSpeedChase     REAL8 0.045             ; 追蹤速度
cChaseDist2     REAL8 20.25             ; 4.5 格的平方：比較「距離平方」就不用開根號
cFlashDist2     REAL8 16.0              ; 4.0 格的平方
cCatchDist2     REAL8 0.25              ; 0.5 格的平方
cKnockStep      REAL8 0.05              ; 擊退每一小步的距離
cKnockProbe     REAL8 0.3               ; 擊退時和牆保持的距離（探測點在前方 0.3 格）

; --- 其他常數 ---
cHalf           REAL8 0.5
cTiny2          REAL8 1.0e-6            ; 距離平方太小（幾乎重疊）時不能拿來當方向
cMinDepth       REAL8 0.15              ; 怪物太靠近鏡頭（或在背後）就不畫
cMaxRatio       REAL8 4.0               ; |transX / transY| 超過這個值，一定在畫面外
cHalfScreenW    REAL8 160.0             ; SCREEN_W / 2
cScreenHf       REAL8 200.0             ; SCREEN_H
cFogScaleM      REAL8 28.444444444444443 ; 和 render.asm 的 cFogScale 相同（256 / 9）
cStartXY        REAL8 1.5               ; 玩家起點 (1.5, 1.5)
cFovPlaneM      REAL8 0.66

; --- 鄰居格的索引差：右、左、下、上 ---
nbrOffsets      SDWORD 1, -1, MAP_W, -MAP_W

; --- 訊息 ---
szMsgFlashHit   BYTE "FLASH! The samurai is stunned - RUN!", 0
szMsgFlashMiss  BYTE "FLASH! ...nothing there.", 0
szMsgCaught     BYTE "The samurai caught you! Back to the start...", 0

; --- 怪物內部狀態 ---
tgtCellX        SDWORD 0                ; 正在前往的格子
tgtCellY        SDWORD 0
patrolIdx       DWORD 0                 ; 目前的巡邏點編號
monVisible      DWORD 0                 ; RenderMonster 算出：這一幀怪物在畫面上看得到

; --- 暫存（浮點）---
monDX           REAL8 0.0               ; 怪物 - 玩家
monDY           REAL8 0.0
monDist2        REAL8 0.0               ; 距離平方
tgtX            REAL8 0.0               ; 目標格中心
tgtY            REAL8 0.0
pushX           REAL8 0.0               ; 擊退方向（單位向量）
pushY           REAL8 0.0
tryX            REAL8 0.0               ; 擊退時的候選位置
tryY            REAL8 0.0
probeX          REAL8 0.0
probeY          REAL8 0.0

; --- BFS ---
bfsDist         BYTE  MAP_W * MAP_H DUP(0)      ; 每一格到目標的步數，0FFh = 走不到
bfsQueue        DWORD MAP_W * MAP_H DUP(0)      ; 佇列（存格子索引 y * MAP_W + x）

; --- RenderMonster 用 ---
sprX            REAL8 0.0
sprY            REAL8 0.0
camDet          REAL8 0.0
invDet          REAL8 0.0
transX          REAL8 0.0
transY          REAL8 0.0
sprScreenX      SDWORD 0
sprSize         SDWORD 0                ; sprite 的寬 = 高（像素）
sprLeft         SDWORD 0                ; 沒裁切前的左上角
sprTop          SDWORD 0
clipX0          SDWORD 0                ; 裁切後實際要畫的範圍 [X0, X1)、[Y0, Y1)
clipX1          SDWORD 0
clipY0          SDWORD 0
clipY1          SDWORD 0
sprFogW         DWORD 0
sprTexX         DWORD 0

; ============================================================================
.code

;-----------------------------------------------------------------------------
Monster_Init PROC
; 怪物回到出生點，清除定身、閃光燈冷卻、無敵。InitGame（開始 / 按 R）時呼叫。
;-----------------------------------------------------------------------------
    fld  g_monSpawnX
    fstp g_monX
    fld  g_monSpawnY
    fstp g_monY
    mov  g_monStun, 0
    mov  g_monChasing, 0
    mov  g_flashCD, 0
    mov  g_invuln, 0
    mov  patrolIdx, 0
    mov  monVisible, 0
    INVOKE Monster_Retarget             ; 目標 = 目前所在格 → 下一幀就會開始找路
    ret
Monster_Init ENDP

;-----------------------------------------------------------------------------
Monster_Retarget PROC
; 把目標設成怪物目前所在的格子：怪物會先回到格子中心，再重新找路。
; 擊退之後、通道塌陷之後呼叫，避免怪物繼續往已經不能走的格子移動。
;-----------------------------------------------------------------------------
    INVOKE PointCell, OFFSET g_monX, OFFSET g_monY
    mov  tgtCellX, eax
    mov  tgtCellY, edx
    ret
Monster_Retarget ENDP

;-----------------------------------------------------------------------------
PointCell PROC pX:DWORD, pY:DWORD
; 座標轉格子：pX、pY 指向兩個 REAL8，回傳 EAX = (int)X、EDX = (int)Y（向零截斷）
; 座標一定是正數，所以截斷就等於無條件捨去。
;-----------------------------------------------------------------------------
    LOCAL cwSave:WORD, cwTrunc:WORD, ix:SDWORD, iy:SDWORD

    fnstcw cwSave
    mov  ax, cwSave
    or   ax, 0C00h                      ; RC 位元設為 11b：FISTP 改成截斷
    mov  cwTrunc, ax
    fldcw cwTrunc
    mov  eax, pX
    fld  REAL8 PTR [eax]
    fistp ix
    mov  eax, pY
    fld  REAL8 PTR [eax]
    fistp iy
    fldcw cwSave                        ; 恢復原本的捨入模式
    mov  eax, ix
    mov  edx, iy
    ret
PointCell ENDP

;-----------------------------------------------------------------------------
Monster_Update PROC
; 每幀呼叫（只在遊戲進行中；開場畫面和暫停時不會呼叫）
;-----------------------------------------------------------------------------
    .IF g_won != 0                      ; 過關後怪物停住
        ret
    .ENDIF

    ; ---- 計時器倒數 ----
    .IF g_flashCD != 0
        dec  g_flashCD
    .ENDIF
    .IF g_invuln != 0
        dec  g_invuln
    .ENDIF

    ; ---- 追蹤還是巡邏：距離平方 < 4.5^2 就追 ----
    INVOKE UpdateMonDist
    mov  g_monChasing, 0
    fld  monDist2
    fcomp cChaseDist2
    fnstsw ax
    sahf
    jae  ChaseDecided
    mov  g_monChasing, 1
ChaseDecided:

    ; ---- 閃光燈：冷卻結束 + 按住 Space ----
    .IF g_flashCD == 0
        INVOKE IsKeyDown, VK_SPACE
        .IF eax != 0
            INVOKE UseFlashlight
        .ENDIF
    .ENDIF

    ; ---- 定身中：不移動、不會抓人 ----
    .IF g_monStun != 0
        dec  g_monStun
        ret
    .ENDIF

    ; ---- 移動，然後判斷有沒有抓到玩家 ----
    INVOKE MoveMonster
    INVOKE UpdateMonDist
    .IF g_invuln == 0
        fld  monDist2
        fcomp cCatchDist2
        fnstsw ax
        sahf
        jae  NotCaught                  ; 距離平方 >= 0.25：沒抓到
        INVOKE CaughtPlayer
NotCaught:
    .ENDIF
    ret
Monster_Update ENDP

;-----------------------------------------------------------------------------
UpdateMonDist PROC
; monDX = 怪物x - 玩家x，monDY = 怪物y - 玩家y，monDist2 = monDX^2 + monDY^2
;-----------------------------------------------------------------------------
    fld  g_monX
    fsub g_posX
    fst  monDX                          ; FST 存值但不彈出
    fmul st(0), st(0)                   ; dx^2
    fld  g_monY
    fsub g_posY
    fst  monDY
    fmul st(0), st(0)                   ; dy^2, dx^2
    faddp st(1), st(0)                  ; dx^2 + dy^2
    fstp monDist2                       ; FPU 堆疊清空
    ret
UpdateMonDist ENDP

;-----------------------------------------------------------------------------
UseFlashlight PROC
; 閃光燈：白光 + 音效 + 冷卻；怪物在畫面上看得到且夠近 → 擊退並定身
;-----------------------------------------------------------------------------
    mov  g_flashCD, FLASH_CD_FRAMES
    INVOKE FlashScreen, 0FFFFFFh, 15
    INVOKE Sound_Play, SND_FLASH

    .IF monVisible != 0
        fld  monDist2
        fcomp cFlashDist2
        fnstsw ax
        sahf
        jae  FlashMiss                  ; 距離平方 >= 4.0^2：太遠
        INVOKE KnockBack
        mov  g_monStun, STUN_FRAMES
        INVOKE SetMessage, OFFSET szMsgFlashHit
        ret
    .ENDIF
FlashMiss:
    INVOKE SetMessage, OFFSET szMsgFlashMiss
    ret
UseFlashlight ENDP

;-----------------------------------------------------------------------------
KnockBack PROC USES ebx
; 把怪物沿「玩家 → 怪物」方向推開最多 1.75 格。
; 每一小步都檢查：新位置的格子、以及再往前 0.3 格的探測點，都必須可以走；
; 只要碰到牆就停在原地，所以絕對不會卡進牆裡。
;-----------------------------------------------------------------------------
    ; ---- 推的方向 = (monDX, monDY) / 距離；兩者幾乎重疊時改用玩家面向 ----
    fld  monDist2
    fcomp cTiny2
    fnstsw ax
    sahf
    jae  DirFromOffset
    fld  g_dirX
    fstp pushX
    fld  g_dirY
    fstp pushY
    jmp  DirReady
DirFromOffset:
    fld  monDist2
    fsqrt                               ; 距離
    fld  monDX
    fdiv st(0), st(1)                   ; monDX / 距離, 距離
    fstp pushX
    fld  monDY
    fdiv st(0), st(1)
    fstp pushY
    fstp st(0)                          ; 丟掉距離，FPU 堆疊清空
DirReady:

    mov  ebx, KNOCK_STEPS
KnockLoop:
    ; 候選位置 try = mon + push * 0.05
    fld  pushX
    fmul cKnockStep
    fadd g_monX
    fstp tryX
    fld  pushY
    fmul cKnockStep
    fadd g_monY
    fstp tryY
    ; 探測點 probe = try + push * 0.3（怪物不要貼到牆上）
    fld  pushX
    fmul cKnockProbe
    fadd tryX
    fstp probeX
    fld  pushY
    fmul cKnockProbe
    fadd tryY
    fstp probeY

    INVOKE PointCell, OFFSET tryX, OFFSET tryY
    INVOKE IsWalkable, eax, edx
    test eax, eax
    jz   KnockDone
    INVOKE PointCell, OFFSET probeX, OFFSET probeY
    INVOKE IsWalkable, eax, edx
    test eax, eax
    jz   KnockDone

    fld  tryX                           ; 兩個都可以走 → 真的移過去
    fstp g_monX
    fld  tryY
    fstp g_monY
    dec  ebx
    jnz  KnockLoop
KnockDone:
    INVOKE Monster_Retarget             ; 被推離格子中心了，重新對齊再找路
    ret
KnockBack ENDP

;-----------------------------------------------------------------------------
CaughtPlayer PROC
; 被抓：紅光、訊息、音效，玩家傳送回起點（保留鑰匙），無敵 2 秒；怪物回到出生點
;-----------------------------------------------------------------------------
    INVOKE FlashScreen, 0FF0000h, 20
    INVOKE SetMessage, OFFSET szMsgCaught
    INVOKE Sound_Play, SND_CAUGHT

    fld  cStartXY                       ; 回到 (1.5, 1.5)，面向東（和 InitGame 相同）
    fstp g_posX
    fld  cStartXY
    fstp g_posY
    fld1
    fstp g_dirX
    fldz
    fstp g_dirY
    fldz
    fstp g_planeX
    fld  cFovPlaneM
    fstp g_planeY
    mov  g_invuln, INVULN_FRAMES

    ; 怪物也回到出生點（右側走廊，離起點約 11 格）：
    ; 巡邏路線的左上角離起點很近，不送回去的話，無敵結束後可能馬上又被抓
    fld  g_monSpawnX
    fstp g_monX
    fld  g_monSpawnY
    fstp g_monY
    INVOKE Monster_Retarget
    ret
CaughtPlayer ENDP

;-----------------------------------------------------------------------------
MoveMonster PROC
; 朝目標格的中心移動；到了就用 BFS 選下一格。
; 追蹤中且和玩家在同一格時，直接朝玩家的座標移動。
;-----------------------------------------------------------------------------
    LOCAL speed:REAL8, monCX:SDWORD, monCY:SDWORD

    ; ---- 速度：追蹤時比較快 ----
    .IF g_monChasing != 0
        fld  cSpeedChase
    .ELSE
        fld  cSpeedPatrol
    .ENDIF
    fstp speed

    ; ---- 和玩家同一格：直接衝向玩家 ----
    .IF g_monChasing != 0
        INVOKE PointCell, OFFSET g_monX, OFFSET g_monY
        mov  monCX, eax
        mov  monCY, edx
        INVOKE PointCell, OFFSET g_posX, OFFSET g_posY
        .IF (eax == monCX) && (edx == monCY)
            INVOKE StepAxis, OFFSET g_monX, OFFSET g_posX, ADDR speed
            INVOKE StepAxis, OFFSET g_monY, OFFSET g_posY, ADDR speed
            mov  eax, monCX             ; 離開這一格後先回到格子中心，再用 BFS 找路
            mov  tgtCellX, eax
            mov  eax, monCY
            mov  tgtCellY, eax
            ret
        .ENDIF
    .ENDIF

    ; ---- 目標格中心 = 格子 + 0.5 ----
    fild tgtCellX
    fadd cHalf
    fstp tgtX
    fild tgtCellY
    fadd cHalf
    fstp tgtY

    ; ---- 兩個方向都只差不到一步：到了 → 對齊中心，選下一格 ----
    fld  tgtX
    fsub g_monX
    fabs
    fcomp speed
    fnstsw ax
    sahf
    ja   NotArrived
    fld  tgtY
    fsub g_monY
    fabs
    fcomp speed
    fnstsw ax
    sahf
    ja   NotArrived

    fld  tgtX
    fstp g_monX
    fld  tgtY
    fstp g_monY
    INVOKE ChooseNextCell
    ret

NotArrived:
    INVOKE StepAxis, OFFSET g_monX, OFFSET tgtX, ADDR speed
    INVOKE StepAxis, OFFSET g_monY, OFFSET tgtY, ADDR speed
    ret
MoveMonster ENDP

;-----------------------------------------------------------------------------
StepAxis PROC pPos:DWORD, pTgt:DWORD, pSpeed:DWORD
; 單一軸往目標靠近：差距 > speed 就走 speed，否則直接到目標。三個參數都指向 REAL8。
;-----------------------------------------------------------------------------
    mov  ecx, pPos
    mov  edx, pTgt
    fld  REAL8 PTR [edx]
    fsub REAL8 PTR [ecx]                ; ST0 = d = 目標 - 目前
    fld  st(0)
    fabs                                ; |d|, d
    mov  eax, pSpeed
    fcomp REAL8 PTR [eax]               ; 比較 |d| 和 speed，彈出 → ST0 = d
    fnstsw ax
    sahf
    jbe  SnapToTarget                   ; |d| <= speed

    ftst                                ; d 是正還是負？
    fnstsw ax
    fstp st(0)                          ; 丟掉 d（FSTP 不會改 AX），FPU 堆疊清空
    sahf
    mov  eax, pSpeed                    ; MOV、FLD 都不會改 CPU 旗標
    fld  REAL8 PTR [ecx]
    jb   StepNeg
    fadd REAL8 PTR [eax]                ; d > 0：往正方向走 speed
    jmp  StepStore
StepNeg:
    fsub REAL8 PTR [eax]                ; d < 0：往負方向走 speed
StepStore:
    fstp REAL8 PTR [ecx]
    ret

SnapToTarget:
    fstp st(0)                          ; 丟掉 d
    fld  REAL8 PTR [edx]
    fstp REAL8 PTR [ecx]                ; 直接到目標
    ret
StepAxis ENDP

;-----------------------------------------------------------------------------
ChooseNextCell PROC USES ebx esi edi
; 怪物在格子中心時呼叫：決定目標、跑 BFS、選出下一格存到 tgtCellX / tgtCellY
;-----------------------------------------------------------------------------
    LOCAL monCX:SDWORD, monCY:SDWORD

    INVOKE PointCell, OFFSET g_monX, OFFSET g_monY
    mov  monCX, eax
    mov  monCY, edx

    ; ---- 1. 目標格 (eax, edx) ----
    .IF g_monChasing != 0
        INVOKE PointCell, OFFSET g_posX, OFFSET g_posY   ; 追蹤：玩家所在格
    .ELSE
        mov  ebx, patrolIdx                             ; 巡邏：目前的巡邏點
        movzx eax, g_patrolCells[ebx * 2]
        movzx edx, g_patrolCells[ebx * 2 + 1]
        .IF (eax == monCX) && (edx == monCY)
            inc  ebx                                    ; 已經到了 → 換下一個巡邏點
            .IF ebx >= PATROL_COUNT
                xor  ebx, ebx
            .ENDIF
            mov  patrolIdx, ebx
            movzx eax, g_patrolCells[ebx * 2]
            movzx edx, g_patrolCells[ebx * 2 + 1]
        .ENDIF
    .ENDIF

    ; ---- 2. 從目標格跑 BFS ----
    imul edx, edx, MAP_W
    add  edx, eax                       ; edx = 目標格索引
    INVOKE BfsFrom, edx

    ; ---- 3. 四個鄰居中，步數最小的那一格 ----
    mov  ebx, monCY
    imul ebx, ebx, MAP_W
    add  ebx, monCX                     ; ebx = 怪物所在格索引
    movzx edx, bfsDist[ebx]             ; edx = 目前最小步數（先用自己這格）
    mov  esi, ebx                       ; esi = 最好的那一格（先用自己這格 = 不動）
    xor  ecx, ecx
PickLoop:
    mov  edi, ebx
    add  edi, nbrOffsets[ecx * 4]       ; edi = 鄰居格索引
    movzx eax, bfsDist[edi]
    cmp  eax, edx
    jae  PickNext                       ; 沒有比較近（牆 = 0FFh，一定不會選到）
    mov  edx, eax
    mov  esi, edi
PickNext:
    inc  ecx
    cmp  ecx, 4
    jl   PickLoop

    ; ---- 索引拆回 (x, y)：x = 索引 MOD MAP_W，y = 索引 / MAP_W ----
    mov  eax, esi
    xor  edx, edx
    mov  ecx, MAP_W
    div  ecx
    mov  tgtCellX, edx
    mov  tgtCellY, eax
    ret
ChooseNextCell ENDP

;-----------------------------------------------------------------------------
BfsFrom PROC USES ebx esi edi, goalIdx:DWORD
; 廣度優先搜尋：從 goalIdx 出發，算出每一格走到目標的最少步數，存到 bfsDist
; （0FFh = 走不到）。佇列 bfsQueue：esi = 隊頭（下一個要處理的），edi = 隊尾。
; 地圖最外圈一定是牆，所以從內部格子往四個方向看都不會超出陣列範圍。
;-----------------------------------------------------------------------------
    ; ---- 全部設成「走不到」----
    mov  edi, OFFSET bfsDist
    mov  ecx, MAP_W * MAP_H
    mov  al, 0FFh
    rep  stosb

    ; ---- 目標格：步數 0，放進佇列 ----
    mov  eax, goalIdx
    mov  bfsDist[eax], 0
    mov  bfsQueue[0], eax
    xor  esi, esi                       ; 隊頭
    mov  edi, 1                         ; 隊尾（佇列裡有 1 個）

BfsLoop:
    cmp  esi, edi
    jae  BfsDone                        ; 佇列空了
    mov  ebx, bfsQueue[esi * 4]         ; 取出一格
    inc  esi
    movzx edx, bfsDist[ebx]
    inc  edx                            ; 鄰居的步數 = 這格 + 1

    xor  ecx, ecx
NbrLoop:
    mov  eax, ebx
    add  eax, nbrOffsets[ecx * 4]       ; eax = 鄰居格索引
    cmp  g_map[eax], CELL_EMPTY
    jne  NbrNext                        ; 牆、門、鑰匙：不能走
    cmp  bfsDist[eax], 0FFh
    jne  NbrNext                        ; 已經走過
    mov  bfsDist[eax], dl
    mov  bfsQueue[edi * 4], eax         ; 放進佇列尾端
    inc  edi
NbrNext:
    inc  ecx
    cmp  ecx, 4
    jl   NbrLoop
    jmp  BfsLoop

BfsDone:
    ret
BfsFrom ENDP

;-----------------------------------------------------------------------------
RenderMonster PROC USES ebx esi edi
; 把怪物畫成永遠面向鏡頭的 sprite（billboard）。在 RenderWalls 之後、PostProcess 之前呼叫，
; 所以怪物也會被暗角和閃光影響。同時算出 monVisible 給閃光燈判斷。
;-----------------------------------------------------------------------------
    LOCAL cwSave:WORD, cwTrunc:WORD

    mov  monVisible, 0

    ; ---- FPU 改成截斷模式（和 RenderWalls 一樣，FISTP 等於 C++ 的 (int)）----
    fnstcw cwSave
    mov  ax, cwSave
    or   ax, 0C00h
    mov  cwTrunc, ax
    fldcw cwTrunc

    ; ---- 1. 怪物相對玩家的位置 ----
    fld  g_monX
    fsub g_posX
    fstp sprX
    fld  g_monY
    fsub g_posY
    fstp sprY

    ; ---- 2. 相機矩陣 [planeX dirX; planeY dirY] 的反矩陣：invDet = 1 / (planeX*dirY - dirX*planeY) ----
    fld  g_planeX
    fmul g_dirY
    fld  g_dirX
    fmul g_planeY
    fsubp st(1), st(0)                  ; planeX*dirY - dirX*planeY
    fstp camDet
    fld1
    fdiv camDet
    fstp invDet

    ; ---- 3. 轉成相機座標 ----
    ; transX = invDet * (dirY * sprX - dirX * sprY)    左右（正 = 畫面右邊）
    fld  g_dirY
    fmul sprX
    fld  g_dirX
    fmul sprY
    fsubp st(1), st(0)
    fmul invDet
    fstp transX
    ; transY = invDet * (planeX * sprY - planeY * sprX) 深度（和牆的 perpDist 可以直接比較）
    fld  g_planeX
    fmul sprY
    fld  g_planeY
    fmul sprX
    fsubp st(1), st(0)
    fmul invDet
    fstp transY

    ; ---- 4. 在背後或太近：不畫 ----
    fld  transY
    fcomp cMinDepth
    fnstsw ax
    sahf
    jbe  RenderDone                     ; transY <= 0.15
    ; 偏到畫面外很遠：不畫（也避免下面 FISTP 溢位）
    fld  transX
    fdiv transY
    fabs
    fcomp cMaxRatio
    fnstsw ax
    sahf
    ja   RenderDone

    ; ---- 5. 螢幕位置與大小 ----
    ; sprScreenX = 160 * (1 + transX / transY)
    fld  transX
    fdiv transY
    fld1
    faddp st(1), st(0)
    fmul cHalfScreenW
    fistp sprScreenX
    ; sprSize = 200 / transY（和牆同樣的公式：怪物剛好一格高，腳踩在地板上）
    fld  cScreenHf
    fdiv transY
    fistp sprSize
    cmp  sprSize, 1
    jl   RenderDone

    ; ---- 6. 閃光燈用：中心那一欄在畫面內，且沒有被牆擋住 → 看得到 ----
    mov  eax, sprScreenX
    cmp  eax, SCREEN_W
    jae  NotVisible                     ; 無號比較：負數也會跳走
    fld  transY
    fcomp g_zBuffer[eax * 8]
    fnstsw ax
    sahf
    jae  NotVisible                     ; transY >= 牆的距離：被牆擋住
    mov  monVisible, 1
NotVisible:

    ; ---- 7. 裁切到畫面內 ----
    mov  eax, sprSize
    sar  eax, 1                         ; 一半大小
    mov  edx, g_horizon
    sub  edx, eax
    mov  sprTop, edx                    ; top = horizon - size/2（跟著走路晃動）
    mov  edx, sprScreenX
    sub  edx, eax
    mov  sprLeft, edx                   ; left = screenX - size/2

    mov  eax, sprTop
    .IF SDWORD PTR eax < 0
        xor  eax, eax
    .ENDIF
    mov  clipY0, eax
    mov  eax, sprTop
    add  eax, sprSize
    .IF SDWORD PTR eax > SCREEN_H
        mov  eax, SCREEN_H
    .ENDIF
    mov  clipY1, eax
    mov  eax, sprLeft
    .IF SDWORD PTR eax < 0
        xor  eax, eax
    .ENDIF
    mov  clipX0, eax
    mov  eax, sprLeft
    add  eax, sprSize
    .IF SDWORD PTR eax > SCREEN_W
        mov  eax, SCREEN_W
    .ENDIF
    mov  clipX1, eax

    ; ---- 8. 霧：和牆一樣依距離混入 FOG_COLOR（展示開關 2 關閉時不加霧）----
    fld  transY
    fmul cFogScaleM
    fistp sprFogW
    .IF sprFogW > FOG_MAX
        mov  sprFogW, FOG_MAX
    .ENDIF
    .IF g_fxFog == 0
        mov  sprFogW, 0
    .ENDIF

    ; ---- 9. 一欄一欄畫 ----
    mov  ebx, clipX0                    ; ebx = 螢幕 x
ColLoop:
    cmp  ebx, clipX1
    jge  RenderDone

    ; 這一欄的牆比怪物近 → 被擋住，整欄跳過
    fld  transY
    fcomp g_zBuffer[ebx * 8]
    fnstsw ax
    sahf
    jae  NextCol

    ; 貼圖 x = (x - left) * 64 / size
    mov  eax, ebx
    sub  eax, sprLeft
    shl  eax, TEX_SHIFT
    cdq
    idiv sprSize
    mov  sprTexX, eax

    mov  esi, clipY0                    ; esi = 螢幕 y
RowLoop:
    cmp  esi, clipY1
    jge  NextCol

    ; 貼圖 y = (y - top) * 64 / size
    mov  eax, esi
    sub  eax, sprTop
    shl  eax, TEX_SHIFT
    cdq
    idiv sprSize
    ; 顏色 = g_tex[(TEX_MONSTER * TEX_PIXELS + 貼圖y * 64 + 貼圖x) * 4]
    shl  eax, TEX_SHIFT
    add  eax, sprTexX
    mov  eax, g_tex[(TEX_MONSTER * TEX_PIXELS) * 4 + eax * 4]

    cmp  eax, COLOR_MAGENTA
    je   NextRow                        ; 透明：不畫，露出後面的牆和地板
    cmp  eax, COLOR_EYE
    je   PutPix                         ; 紅眼：不加霧（發光）
    cmp  sprFogW, 0
    je   PutPix
    INVOKE ColorMix, eax, FOG_COLOR, sprFogW
PutPix:
    mov  edx, esi                       ; g_frame[(y * SCREEN_W + x) * 4]
    imul edx, edx, SCREEN_W
    add  edx, ebx
    mov  g_frame[edx * 4], eax
NextRow:
    inc  esi
    jmp  RowLoop

NextCol:
    inc  ebx
    jmp  ColLoop

RenderDone:
    fldcw cwSave                        ; 恢復捨入模式
    ret
RenderMonster ENDP

END
