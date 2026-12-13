# 分工與待辦清單

截止：**12/21 24:00** 繳交原始碼與書面報告，另有上台 demo。

每個 TODO 在原始碼裡都有 `TODO(B)`、`TODO(C)`、`TODO(D)` 標記和逐步說明，
並對應 `prototype/raycaster_v2.cpp` 裡同名的 C++ 函式。

## 分工

| 角色 | 檔案 | 工作內容 |
|---|---|---|
| A 平台與整合 | `main.asm`、`gdi.asm`、`draw.asm`、`data.asm`、`level.asm` | 已完成基礎版；負責合併、建置、書面報告整合、demo 流程 |
| B 遊戲邏輯 | `game.asm` | 移動、轉向、碰撞、鑰匙／門／出口、走路晃動 |
| C 3D 算圖 | `render.asm` | `RenderWalls`（Raycasting 核心） |
| D 貼圖與效果 | `textures.asm`、`effects.asm` | 五張貼圖、暗角、閃光、小地圖光線 |

## 待辦

### B — game.asm
- [x] `IsWalkable`
- [x] `Rotate`（左右轉，dir 和 plane 一起轉）
- [x] `TryMove`（x、y 分開檢查碰撞）
- [x] `Interact`（撿鑰匙、開門、過關、閃光、訊息）
- [x] `UpdateGame`：讀鍵盤、呼叫上面的副程式、走路晃動

### C — render.asm
- [x] `RenderWalls` 第 (1)~(7) 步：先用單色畫出牆的形狀
- [x] 第 (6) 步填 `g_hitX`、`g_hitY`（小地圖光線要用）
- [x] 第 (8)~(10) 步：貼圖、南北向牆面變暗、霧

### D — textures.asm、effects.asm
- [x] `PostProcess`（暗角＋閃光）
- [x] `GenVignette`
- [x] `GenBrick`、`GenStone`、`GenDoor`、`GenExit`、`GenKey`
- [x] `RenderMinimap` 加上光線

### A — 整合
- [ ] 每週合併各分支，確認 `main` 可建置、可執行
- [ ] 書面報告大綱與整合
- [ ] demo 腳本（展示順序、誰講哪一段）
- [x] 開場畫面、暫停、展示模式（1/2/3）、最佳紀錄、音效
- [x] 黑武士怪物（BFS 追蹤、閃光燈、sprite + z-buffer）、通道塌陷

## 建議時程

| 日期 | 目標 |
|---|---|
| 12/2 ~ 12/7 | 能走動（B）＋單色 3D 牆（C）＋暗角（D） |
| 12/8 ~ 12/14 | 鑰匙／門／出口完整（B）＋貼圖與霧（C、D）→ **遊戲可以從頭玩到尾** |
| 12/15 ~ 12/18 | 修 bug、補註解、寫報告；不再加新功能 |
| 12/19 ~ 12/21 | 練習 demo、繳交 |

## 測試方式

- 建置：`build.bat`，沒有錯誤才 commit
- 畫面出現**洋紅色**：代表有東西還沒實作（棋盤格貼圖）或讀到不認得的格子
- 數值比對：在 C++ 原型和組合語言版用同樣的起點、角度，比較同一欄的 `perpDist`、`lineH`
