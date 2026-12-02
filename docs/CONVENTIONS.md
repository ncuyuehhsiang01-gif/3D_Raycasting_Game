# 程式撰寫規範

四個人寫同一個程式，介面一致比個人風格重要。動手前請讀完。

## 1. 呼叫慣例（最重要）

| 項目 | 規則 |
|---|---|
| 呼叫方式 | 一律 `INVOKE`，stdcall（由 `.MODEL flat, stdcall` 決定） |
| 可自由使用 | `EAX`、`ECX`、`EDX`（呼叫別的副程式後，不能指望它們還在） |
| 必須保留 | `EBX`、`ESI`、`EDI`、`EBP`：有用到就寫 `USES` |
| 回傳值 | 放在 `EAX` |
| FPU 堆疊 | **副程式結束時必須是空的**。每個 `fld` 都要有對應的 `fstp` / `fistp` / `fcomp` |

FPU 堆疊沒清乾淨是最難找的 bug：堆疊只有 8 格，累積滿了之後所有浮點運算都會變成 NaN，
而且出錯的地方通常離真正的錯誤很遠。

## 2. 命名

| 種類 | 規則 | 範例 |
|---|---|---|
| 共用全域變數 | `g_` 開頭 | `g_posX`、`g_frame` |
| 常數 | 全大寫加底線 | `SCREEN_W`、`CELL_DOOR` |
| 浮點常數 | `c` 開頭 | `cMoveSpeed`、`cRotCos` |
| 字串 | `sz` 開頭；格式字串 `fmt` 開頭 | `szMsgKey`、`fmtFps` |
| 共用副程式 | 大寫開頭；工具類加模組前綴 | `RenderWalls`、`Draw_Line` |

**MASM 6.11 預設不分大小寫**（對外符號除外），所以不要用「只差大小寫」的兩個名稱。

**避開已被占用的名稱**：Irvine32 已經用掉 `SetTextColor`（主控台用）、`red`、`green`、
`blue`、`white`、`black`、`yellow`、`gray`、`TAB` 等，不要拿來當變數或標籤名稱。

## 3. 共用介面

- 所有共用的常數、全域變數、副程式都宣告在 `include/raycaster.inc`。
- 共用全域變數**定義**在 `src/data.asm`，**宣告**（`EXTERNDEF`）在 `raycaster.inc`，兩邊都要加。
- 只有自己模組用的變數和副程式，定義在自己的檔案裡（副程式要在檔案開頭寫 `PROTO`）。
- **要改 `raycaster.inc` 前先在群組說**，改完提醒大家 pull。

## 4. 顏色格式

- 像素緩衝區、貼圖：`00RRGGBBh`（例如紅色 `0FF0000h`）
- GDI 文字顏色（`HUD_*`）：`00BBGGRRh`，**順序相反**，只在 `gdi.asm` 用到
- 十六進位數字開頭是字母時要補 `0`：`0FF0000h` 不是 `FF0000h`

## 5. 註解

- 每個檔案開頭：用途、負責人、對應的 C++ 函式、目前狀態
- 每個副程式開頭：做什麼、參數、回傳值
- 重要的指令右邊寫「為什麼」，不要只是把指令翻成中文
  （好：`shl eax, 6 ; * TEX_SIZE`；不好：`shl eax, 6 ; eax 左移 6 位`）
- 存檔編碼用 **UTF-8（不要 BOM）**，換行用 **CRLF**（`.gitattributes` 已設定）

## 6. MASM 6.11 的限制

課程工具很舊，下列寫法**不能用**：

| 不能用 | 改用 |
|---|---|
| `FCOMI`、`FUCOMI` | `fcomp x` → `fnstsw ax` → `sahf` → `ja / jb / je` |
| `CMOVcc` | 一般的條件跳躍 |
| SSE（`movss`、`xmm` 暫存器…） | x87 FPU |
| `.686` | 不用寫，`raycaster.inc` 已設定 `.386` + `.387` |

## 7. Git 流程

1. 開始工作前先 `git pull`
2. 每個人在自己的分支工作（例如 `feature/game-movement`）
3. **能建置成功才 commit**（`build.bat` 跑過）
4. commit 訊息寫清楚做了什麼，例如 `game: 完成 TryMove 與碰撞`
5. 合併回 `main` 前，確認 `main` 也能建置、能執行
