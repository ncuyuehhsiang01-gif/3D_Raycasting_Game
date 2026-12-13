# 3D Raycasting Game — 組合語言 3D 迷宮逃脫

國立中央大學「組合語言與系統程式」期末專題。

用 **x86 組合語言（MASM）** 寫出的第一人稱 3D 迷宮遊戲，畫面原理和 1992 年
《德軍總部 3D》相同（**Raycasting**）。3D 運算、貼圖產生、畫面效果全部由組合語言完成；
Windows GDI 只負責把算好的像素貼到視窗上。

> **目前進度：遊戲完成，可以從頭玩到尾**
> 3D 牆面、移動與碰撞、程序化貼圖、霧、暗角、走路晃動、閃光、小地圖都已完成，
> 另外加上開場畫面、暫停、展示模式開關、最佳紀錄存檔、音效，
> 以及會追人的怪物「黑武士」、閃光燈、拿到鑰匙後通道塌陷。

## 功能

| 功能 | 說明 |
|---|---|
| Raycasting 3D 算圖 | DDA 找牆、垂直距離（無魚眼）、依距離決定牆高 |
| 程序化貼圖 | 磚牆、長青苔的石牆、木門、發光出口、鑰匙方塊，全部用整數雜湊在啟動時算出來 |
| 畫面效果 | 有顏色的霧、暗角、走路晃動、撿鑰匙／開門／過關閃光 |
| **怪物：黑武士** | 64×64 像素畫 sprite（billboard），用 z-buffer 判斷被牆遮擋、去背、加霧，紅眼不受霧影響。平時繞中央石室巡邏，距離 4.5 格內改為追蹤，用 **BFS 最短路徑**繞過牆角 |
| **閃光燈** | 按空白鍵（冷卻 5 秒）。黑武士在視野內、沒被牆擋住、距離 4 格內 → 擊退 1.75 格（不會卡進牆）並定身 3 秒 |
| **被抓懲罰** | 距離 0.5 格內被抓：紅光、傳送回起點（保留鑰匙）、無敵 2 秒，黑武士回到出生點 |
| **通道塌陷** | 拿到鑰匙時，左右兩條通道 (1,10)、(14,10) 變成石牆，只剩中間一條路回到木門（已用 BFS 驗證不會封死） |
| 開場畫面 | 鏡頭在迷宮裡自動環顧，顯示標題、操作說明、最佳紀錄 |
| 暫停 | 按 P 暫停，計時同時停止 |
| 展示模式 | 按 1／2／3 即時開關貼圖、霧、暗角，demo 時逐層展示每項技術 |
| 最佳紀錄 | 過關時間存在 `best_time.dat`，破紀錄時顯示 `NEW RECORD!` |
| 音效 | 8-bit 風格音效（自己合成，無版權問題），用 `waveOut` 預先載入記憶體、裝置保持開啟，延遲很低 |
| 小地圖與除錯資訊 | 左上角小地圖含視線光線；按 Tab 顯示座標、角度、FPS、開關狀態 |

---

## 遊戲玩法

| 按鍵 | 功能 |
|---|---|
| Enter | 在開場畫面開始遊戲 |
| W / S、↑ / ↓ | 前進、後退 |
| A / D、← / → | 左轉、右轉 |
| 空白鍵 | 閃光燈（冷卻 5 秒） |
| P | 暫停／繼續 |
| R | 重新開始 |
| 1 / 2 / 3 | 展示模式：開關貼圖／霧／暗角 |
| Tab | 顯示／隱藏除錯資訊（座標、角度、FPS、開關狀態） |
| Esc | 離開 |

**目標**：找到**金色鑰匙** → 打開**木門** → 碰到**綠色出口**，越快越好。
小心在走廊巡邏的**黑武士**，被追上時用閃光燈把它定住再逃。

---

## 建置與執行

使用課程提供的工具：**MASM 6.11 + Incremental Linker 5.10**（`windbg` 資料夾）。

1. 資料夾放成這樣（`build.bat` 會自動往上找 `windbg`，也可以在 `build.bat` 裡手動設定 `KIT`）：
   ```
   Final_Project\
   ├─ windbg\windbg\          ← 課程工具：ML.EXE、LINK.EXE、Irvine32、Kernel32.lib…
   └─ 3D_Raycasting_Game\     ← 本專案
   ```
2. 雙擊 `build.bat`，或在命令提示字元執行：
   ```
   build.bat          只建置
   build.bat run      建置完直接執行
   ```
3. 產出：`build\raycaster.exe`（另有 `.pdb`，可以用 WinDbg 除錯）

執行時會同時開一個**主控台視窗**，用來顯示 `[main]`、`[gdi]` 開頭的除錯訊息。

> **為什麼不需要 gdi32.lib、winmm.lib？**
> 課程工具沒有附這兩個 lib，所以程式在執行時用 `LoadLibraryA` + `GetProcAddress`
> 動態取得 GDI 函式（`src/gdi.asm`）和 `PlaySoundA`（`src/sound.asm`）。建置時只需要
> `Kernel32.lib`、`User32.lib`、`Irvine32.lib`，不用額外安裝任何東西。

音效檔在 `assets/sounds/`，程式會從 exe 所在的 `build\` 往上一層找，所以雙擊 exe 或用
`build.bat run` 執行都聽得到。找不到音效檔時遊戲照常執行，只是沒有聲音。

最佳紀錄會寫在執行時的工作資料夾裡的 `best_time.dat`（用 `build.bat run` 執行時就是專案根目錄），
這個檔案不會上傳 GitHub。刪掉它就能清除紀錄。

---

## 資料夾結構

```
3D_Raycasting_Game/
├─ README.md            本文件
├─ build.bat            一鍵建置腳本
├─ .gitignore           不上傳的檔案（建置產物、課程工具）
├─ .gitattributes       換行格式設定（.asm / .inc / .bat 固定 CRLF）
│
├─ src/                 組合語言原始碼（每個 .asm 是一個模組）
├─ include/             共用宣告檔（.inc）
├─ assets/sounds/       音效檔（.wav）
├─ tools/               輔助工具（音效產生器）
├─ prototype/           C++ 原型（演算法對照用）
├─ docs/                開發文件
└─ build/               建置產物（自動產生，不上傳）
```

### `src/` — 組合語言原始碼

每個檔案是一個獨立模組，分開組譯後再連結成一個 `.exe`。
模組之間只透過 `include/raycaster.inc` 宣告的全域變數和副程式溝通。

| 檔案 | 內容 | 負責 | 狀態 |
|---|---|---|---|
| `main.asm` | 程式進入點 `start`、註冊並建立視窗、訊息處理 `WndProc`、主迴圈與 FPS 計算 | A 平台 | ✅ 完成 |
| `gdi.asm` | 動態載入 gdi32、建立雙緩衝 DC、`Gfx_Present` 把畫面放大貼到視窗、HUD 文字、`IsKeyDown` 讀鍵盤 | A 平台 | ✅ 完成 |
| `draw.asm` | 共用繪圖工具：`Draw_Pixel`、`Draw_FillRect`、`Draw_Line`，以及整數顏色運算 `ColorShade`、`ColorMix` | A 平台 | ✅ 完成 |
| `data.asm` | 所有共用全域變數的定義：像素緩衝區、地圖、玩家狀態、貼圖與各種表格 | 共用 | ✅ 完成 |
| `level.asm` | 關卡地圖資料（16×16，ASCII 數字表示格子種類） | 共用 | ✅ 完成 |
| `game.asm` | 遊戲邏輯：初始化、讀鍵盤、移動與碰撞、轉向、鑰匙／門／出口互動、走路晃動 | B 遊戲邏輯 | ✅ 完成 |
| `render.asm` | 3D 算圖：`RenderBackground`（天花板、地板、霧）、`RenderWalls`（**Raycasting 核心**，拆成 `CastRay`、`DrawColumn`） | C 3D 算圖 | ✅ 完成 |
| `textures.asm` | 啟動時產生的表格：五張 64×64 程序化貼圖、暗角表、晃動表、雜湊函數 `Hash` | D 貼圖與效果 | ✅ 完成 |
| `effects.asm` | 後製效果 `PostProcess`（暗角、閃光）、左上角小地圖 `RenderMinimap` | D 貼圖與效果 | ✅ 完成 |
| `ui.asm` | 遊戲流程：開場畫面（鏡頭自動旋轉）、暫停、展示模式開關、按鍵分派 `Ui_OnKey` | A 平台 | ✅ 完成 |
| `record.asm` | 最佳紀錄：用 Irvine32 檔案函式讀寫 `best_time.dat` | A 平台 | ✅ 完成 |
| `sound.asm` | 音效：動態載入 `winmm.dll` 的 `waveOut` API，啟動時把 `assets/sounds/` 的音效讀進記憶體、裝置保持開啟（低延遲） | A 平台 | ✅ 完成 |
| `monster.asm` | 黑武士：BFS 巡邏／追蹤 AI、閃光燈擊退與定身、被抓判定、`RenderMonster`（billboard sprite、z-buffer 遮擋、去背、霧） | A 平台 | ✅ 完成 |

### `include/` — 共用宣告

| 檔案 | 內容 |
|---|---|
| `raycaster.inc` | ★ **全組共用的介面合約**：組譯環境設定、所有常數（畫面大小、格子種類、顏色…）、全域變數宣告（`EXTERNDEF`）、每個模組對外公開的副程式（`PROTO`）、呼叫慣例。**修改前請先告知全組。** |
| `win32.inc` | Irvine32 沒有提供的 Win32 宣告：`RECT`、`MSGStruct`、`WNDCLASS`、`BITMAPINFOHEADER` 等結構，視窗訊息與 GDI 常數，kernel32／user32 函式原型 |
| `samurai.inc` | 黑武士的 64×64 像素畫：一個字元一個像素（寫法和 `level.asm` 的地圖相同），由 `textures.asm` 的 `GenMonster` 依調色盤轉成貼圖 |

`Irvine32.inc`、`SmallWin.inc` 等課程檔案不放在這裡，建置時直接從 `windbg` 資料夾讀取。

### `assets/sounds/` — 音效

8-bit 風格音效，全部由 `tools/gen_sounds.py` 用方波、三角波、雜訊合成，沒有使用外部素材，沒有版權問題。

| 檔案 | 時機 | 內容 |
|---|---|---|
| `key.wav` | 撿到鑰匙 | 明亮的上行琶音，接著通道塌陷的隆隆聲 |
| `door.wav` | 開門 | 喀一聲解鎖 + 低沉的門板滑動聲 |
| `win.wav` | 過關 | 短小的勝利旋律（方波主旋律 + 三角波低音） |
| `pause.wav` | 暫停 | 兩個音往下 |
| `resume.wav` | 繼續 | 兩個音往上 |
| `flash.wav` | 閃光燈 | 「啪」一聲加上往上衝的高頻掃頻 |
| `caught.wav` | 被黑武士抓到 | 刺耳的下行音加上不和諧的低音 |

### `tools/` — 輔助工具

| 檔案 | 內容 |
|---|---|
| `gen_sounds.py` | 音效產生器（只用 Python 標準函式庫）。想調整音色就改參數，執行 `python tools/gen_sounds.py` 重新產生 `assets/sounds/*.wav` |

### `prototype/` — C++ 原型

在寫組合語言之前，先用 C++ 驗證演算法和遊戲流程。函式名稱和 `src/` 的副程式一一對應，
組合語言版數值不對時，可以在 C++ 版同一個位置印出變數來比對。

| 檔案 | 內容 |
|---|---|
| `raycaster_v2.cpp` | **目前的對照版本**：64×64 程序化貼圖、有色霧、暗角、走路晃動、事件閃光 |
| `raycaster.cpp` | 第一版（16×16 簡單貼圖），保留作開發紀錄 |
| `README.md` | 原型的建置方式（Visual Studio）與除錯比對方法 |

### `docs/` — 開發文件

| 檔案 | 內容 |
|---|---|
| `CONVENTIONS.md` | **程式撰寫規範（必讀）**：呼叫慣例、暫存器保留規則、FPU 堆疊規則、命名規則、顏色格式、MASM 6.11 不能用的指令、Git 流程 |
| `TASKS.md` | 分工表、每個人的待辦清單、建議時程、測試方法 |
| `B_DEV_LOG.md` | B 組（遊戲邏輯）開發紀錄 |
| `C_DEV_LOG.md` | C 組（3D 算圖）開發紀錄 |

### `build/` — 建置產物（不上傳 GitHub）

由 `build.bat` 自動產生：每個模組的 `.obj`、`.lst`（組譯清單，可以看到每行指令的機器碼），
以及最終的 `raycaster.exe`、`raycaster.pdb`。

---

## 程式架構

### 每一幀的流程

```
         ┌──────────────────────────────────────────────────────────────┐
         │                       main.asm 主迴圈                         │
         └──────────────────────────────────────────────────────────────┘
               │
   Ui_Update ─► UpdateGame ─► Monster_Update ─► RenderBackground ─► RenderWalls ─► RenderMonster ─► PostProcess ─► Ui_DimScreen ─► RenderMinimap ─► Gfx_Present
   (ui)         (game)        (monster)          (render)            (render)       (monster)        (effects)      (ui)             (effects)        (gdi)
   開場／暫停    讀鍵盤、移動   AI、閃光燈、       天花板、地板        Raycasting      黑武士 sprite    暗角、閃光      開場／暫停時     小地圖           放大貼到視窗
   時跳過遊戲                  被抓判定                               畫牆 + z-buffer （比牆近才畫）                   畫面變暗         （開場時不畫）   + HUD 文字
```

遊戲狀態（`g_gameState`，見 `src/ui.asm`）：

```
STATE_TITLE ──Enter──► STATE_PLAY ◄──P──► STATE_PAUSE
                         │  ▲                  │
                         └R─┘ ◄───────R────────┘
```

所有算圖都寫進同一塊**像素緩衝區** `g_frame`（320×200，每個像素一個 DWORD，格式
`00RRGGBBh`），最後由 `Gfx_Present` 放大 3 倍顯示成 960×600。

### 啟動流程

```
Gdi_Load → 建立視窗 → Gfx_Init → InitTables → InitGame → Record_Load → Sound_Init → Ui_Init → 進入主迴圈
(動態載入)              (雙緩衝)   (產生貼圖)   (載入關卡)  (讀最佳紀錄)  (載入音效)   (開場畫面)
```

---

## 分工

| 角色 | 負責檔案 | 工作內容 |
|---|---|---|
| A 平台與整合 | `main.asm`、`gdi.asm`、`draw.asm`、`data.asm`、`level.asm`、`ui.asm`、`record.asm`、`sound.asm` | 平台層、開場／暫停／展示模式／紀錄／音效、合併分支、報告整合、demo 流程 |
| B 遊戲邏輯 | `game.asm` | 移動、轉向、碰撞、鑰匙／門／出口 |
| C 3D 算圖 | `render.asm` | Raycasting 畫牆 |
| D 貼圖與效果 | `textures.asm`、`effects.asm` | 程序化貼圖、暗角、閃光、小地圖光線 |

詳細待辦與時程見 [`docs/TASKS.md`](docs/TASKS.md)，撰寫規範見 [`docs/CONVENTIONS.md`](docs/CONVENTIONS.md)。
