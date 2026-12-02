# 3D Raycasting Game — 組合語言 3D 迷宮逃脫

國立中央大學「組合語言與系統程式」期末專題。

用 **x86 組合語言（MASM）** 寫出的第一人稱 3D 迷宮遊戲，畫面原理和 1992 年
《德軍總部 3D》相同（**Raycasting**）。3D 運算、貼圖產生、畫面效果全部由組合語言完成；
Windows GDI 只負責把算好的像素貼到視窗上。

> **目前進度：基礎架構完成**
> 視窗、主迴圈、HUD、小地圖、天花板／地板已可執行。
> 3D 牆面、移動、貼圖、後製效果由各組員依 [`docs/TASKS.md`](docs/TASKS.md) 實作中。

---

## 遊戲玩法

| 按鍵 | 功能 |
|---|---|
| W / S、↑ / ↓ | 前進、後退 |
| A / D、← / → | 左轉、右轉 |
| Tab | 顯示／隱藏除錯資訊（座標、角度、FPS） |
| R | 重新開始 |
| Esc | 離開 |

**目標**：找到**金色鑰匙** → 打開**木門** → 碰到**綠色出口**，越快越好。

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

> **為什麼不需要 gdi32.lib？**
> 課程工具沒有附 `gdi32.lib`，所以程式在執行時用 `LoadLibraryA("gdi32.dll")` +
> `GetProcAddress` 動態取得 GDI 函式（見 `src/gdi.asm`）。建置時只需要
> `Kernel32.lib`、`User32.lib`、`Irvine32.lib`，不用額外安裝任何東西。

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
| `game.asm` | 遊戲邏輯：初始化、讀鍵盤、移動與碰撞、轉向、鑰匙／門／出口互動、走路晃動 | B 遊戲邏輯 | 🟡 部分完成 |
| `render.asm` | 3D 算圖：`RenderBackground`（天花板、地板、霧）、`RenderWalls`（**Raycasting 核心**） | C 3D 算圖 | 🟡 部分完成 |
| `textures.asm` | 啟動時產生的表格：五張 64×64 程序化貼圖、暗角表、晃動表、雜湊函數 `Hash` | D 貼圖與效果 | 🟡 部分完成 |
| `effects.asm` | 後製效果 `PostProcess`（暗角、閃光）、左上角小地圖 `RenderMinimap` | D 貼圖與效果 | 🟡 部分完成 |

### `include/` — 共用宣告

| 檔案 | 內容 |
|---|---|
| `raycaster.inc` | ★ **全組共用的介面合約**：組譯環境設定、所有常數（畫面大小、格子種類、顏色…）、全域變數宣告（`EXTERNDEF`）、每個模組對外公開的副程式（`PROTO`）、呼叫慣例。**修改前請先告知全組。** |
| `win32.inc` | Irvine32 沒有提供的 Win32 宣告：`RECT`、`MSGStruct`、`WNDCLASS`、`BITMAPINFOHEADER` 等結構，視窗訊息與 GDI 常數，kernel32／user32 函式原型 |

`Irvine32.inc`、`SmallWin.inc` 等課程檔案不放在這裡，建置時直接從 `windbg` 資料夾讀取。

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
   UpdateGame ─► RenderBackground ─► RenderWalls ─► PostProcess ─► RenderMinimap ─► Gfx_Present
   (game)        (render)            (render)       (effects)      (effects)        (gdi)
   讀鍵盤、移動   天花板、地板        Raycasting      暗角、閃光      小地圖           放大貼到視窗
                                     畫牆                                            + HUD 文字
```

所有算圖都寫進同一塊**像素緩衝區** `g_frame`（320×200，每個像素一個 DWORD，格式
`00RRGGBBh`），最後由 `Gfx_Present` 放大 3 倍顯示成 960×600。

### 啟動流程

```
Gdi_Load → 建立視窗 → Gfx_Init → InitTables → InitGame → 進入主迴圈
(動態載入)              (雙緩衝)   (產生貼圖)   (載入關卡)
```

---

## 分工

| 角色 | 負責檔案 | 工作內容 |
|---|---|---|
| A 平台與整合 | `main.asm`、`gdi.asm`、`draw.asm`、`data.asm`、`level.asm` | 平台層、合併分支、報告整合、demo 流程 |
| B 遊戲邏輯 | `game.asm` | 移動、轉向、碰撞、鑰匙／門／出口 |
| C 3D 算圖 | `render.asm` | Raycasting 畫牆 |
| D 貼圖與效果 | `textures.asm`、`effects.asm` | 程序化貼圖、暗角、閃光、小地圖光線 |

詳細待辦與時程見 [`docs/TASKS.md`](docs/TASKS.md)，撰寫規範見 [`docs/CONVENTIONS.md`](docs/CONVENTIONS.md)。
