// ============================================================================
//  raycaster.cpp  —  3D Raycasting 迷宮逃脫：C++ 原型 (Win32 + GDI)
// ----------------------------------------------------------------------------
//  用途：在寫 MASM 版之前，先用 C++ 驗證演算法與遊戲流程。
//        組合語言版算出的數值不對時，可以拿同一個輸入和這份程式比對。
//
//  結構刻意切成和之後 MASM 版一樣的副程式（PROC）：
//      InitGame / UpdateGame / TryMove / Interact / Rotate
//      RenderBackground / RenderWalls / WallColor / RenderMinimap / Present
//
//  編譯方式（擇一）：
//    [Visual Studio] 建立「空專案」→ 加入此檔 → 直接建置執行
//                    （下方 #pragma 已自動連結 user32/gdi32，並設定為視窗程式）
//    [VS 開發人員命令提示字元]
//        cl /utf-8 /O2 /EHsc raycaster.cpp
//    [MinGW g++]
//        g++ -O2 raycaster.cpp -o raycaster.exe -mwindows -lgdi32
//
//  操作：W/S 或 ↑/↓ 前進後退，A/D 或 ←/→ 轉向
//        Tab 切換除錯資訊，R 重新開始，Esc 離開
//  目標：找到金色鑰匙 → 打開棕色的門 → 碰到綠色出口
// ============================================================================

#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <cmath>
#include <cstdio>
#include <cstdint>
#include <cstdlib>
#include <cstring>

#ifdef _MSC_VER
#pragma comment(lib, "user32.lib")
#pragma comment(lib, "gdi32.lib")
#pragma comment(linker, "/SUBSYSTEM:WINDOWS")
#endif

// ============================================================================
// [1] 常數
// ============================================================================
static const int SCREEN_W = 320;               // 內部算圖解析度（像素緩衝區大小）
static const int SCREEN_H = 200;
static const int SCALE    = 3;                 // 放大倍率，視窗實際大小 960x600
static const int WIN_W    = SCREEN_W * SCALE;
static const int WIN_H    = SCREEN_H * SCALE;

static const int MAP_W = 16;                   // 地圖大小（格）
static const int MAP_H = 16;

static const double MOVE_SPEED    = 0.06;      // 每幀移動距離（格）
static const double ROT_SPEED     = 0.045;     // 每幀旋轉角度（弧度）
static const double PLAYER_RADIUS = 0.2;       // 玩家碰撞半徑，避免臉貼牆
static const double FOV_PLANE     = 0.66;      // 相機平面長度，約等於 66 度視角
static const double FOG_DIST      = 14.0;      // 超過這個距離牆面最暗

// 旋轉只會用到「固定角度」的 sin/cos，所以先算好當常數。
// → 組合語言版可以直接把這兩個值寫死在 .data，執行時完全不用三角函數。
static const double ROT_COS = cos(ROT_SPEED);
static const double ROT_SIN = sin(ROT_SPEED);

// 地圖格子種類
enum Cell : uint8_t {
    EMPTY      = 0,     // 空地，可以走
    WALL_BRICK = 1,     // 紅磚牆
    WALL_STONE = 2,     // 灰石牆
    DOOR       = 3,     // 門：有鑰匙才能打開
    EXIT       = 4,     // 出口：碰到就過關
    KEY        = 5      // 鑰匙：碰到就撿起來
};

// 關卡地圖：一個字元一格，數字對應上面的 Cell
static const char* LEVEL[MAP_H] = {
    "1111111111111111",
    "1000000020000001",
    "1011110020111101",
    "1010000000000101",
    "1010222222220101",
    "1000200000020001",
    "1110200040020111",   // 4 = 出口，被關在中間的房間裡
    "1000200000020001",
    "1010222232220101",   // 3 = 房間唯一的門
    "1010000000000101",
    "1011111011111101",
    "1000000010000001",
    "1011101010111101",
    "1000001000100051",   // 5 = 鑰匙，在右下角
    "1000000000000001",
    "1111111111111111",
};

// ============================================================================
// [2] 全域變數（對應 MASM 的 .data 區段）
// ============================================================================
static uint8_t g_map[MAP_H][MAP_W];            // 執行中的地圖（撿鑰匙、開門會改它）

// 玩家狀態：位置、面向向量 dir、相機平面 plane（和 dir 垂直）
static double g_posX, g_posY;
static double g_dirX, g_dirY;
static double g_planeX, g_planeY;

// 遊戲狀態
static bool  g_hasKey;
static bool  g_won;
static bool  g_showDebug = true;
static DWORD g_startTick, g_endTick;
static char  g_message[64];
static DWORD g_msgTick;

// 畫面
static uint32_t   g_frame[SCREEN_W * SCREEN_H]; // 像素緩衝區，格式 0x00RRGGBB
static BITMAPINFO g_bmi;
static HDC        g_memDC;                      // 雙緩衝用的記憶體 DC
static HBITMAP    g_memBmp;
static HFONT      g_font;

// 每一欄光線打到牆的座標，給小地圖畫光線用（除錯神器）
static double g_hitX[SCREEN_W];
static double g_hitY[SCREEN_W];

static int g_fps;

// ============================================================================
// [3] 遊戲邏輯
// ============================================================================

// 顯示一則畫面訊息，約 2 秒後消失
static void SetMessage(const char* text)
{
    snprintf(g_message, sizeof(g_message), "%s", text);
    g_msgTick = GetTickCount();
}

// 初始化（或按 R 重新開始）
static void InitGame()
{
    // 把關卡字串轉成數字陣列
    for (int y = 0; y < MAP_H; y++)
        for (int x = 0; x < MAP_W; x++)
            g_map[y][x] = (uint8_t)(LEVEL[y][x] - '0');

    // 站在 (1,1) 那格的中央，面向東方（+x）
    // 注意：地圖的 y 軸往下增加，所以面向 +x 時，右手邊是 +y
    g_posX   = 1.5;       g_posY   = 1.5;
    g_dirX   = 1.0;       g_dirY   = 0.0;
    g_planeX = 0.0;       g_planeY = FOV_PLANE;

    g_hasKey    = false;
    g_won       = false;
    g_startTick = GetTickCount();
    g_endTick   = 0;
    SetMessage("Find the KEY, open the DOOR, reach the EXIT!");
}

// 判斷某格能不能走進去
static bool IsWalkable(int cx, int cy)
{
    if (cx < 0 || cx >= MAP_W || cy < 0 || cy >= MAP_H) return false;
    return g_map[cy][cx] == EMPTY;
}

// 玩家「撞到」某格時的互動：撿鑰匙、開門、過關
static void Interact(int cx, int cy)
{
    if (cx < 0 || cx >= MAP_W || cy < 0 || cy >= MAP_H) return;

    switch (g_map[cy][cx]) {
    case KEY:
        g_map[cy][cx] = EMPTY;
        g_hasKey = true;
        SetMessage("Got the KEY! Now find the door.");
        break;
    case DOOR:
        if (g_hasKey) {
            g_map[cy][cx] = EMPTY;
            SetMessage("The door is open!");
        } else {
            SetMessage("The door is locked. You need a key.");
        }
        break;
    case EXIT:
        if (!g_won) {
            g_won = true;
            g_endTick = GetTickCount();
        }
        break;
    default:
        break;          // 一般牆壁：什麼都不做
    }
}

// 移動玩家：x 和 y 分開檢查碰撞
// 好處 1：不會穿牆。好處 2：斜著撞牆時可以「貼著牆滑行」。
static void TryMove(double dx, double dy)
{
    // --- X 方向 ---
    if (dx != 0.0) {
        double nx = g_posX + dx;
        int cx = (int)(nx + (dx > 0 ? PLAYER_RADIUS : -PLAYER_RADIUS));
        int cy = (int)g_posY;
        if (IsWalkable(cx, cy)) g_posX = nx;
        else                    Interact(cx, cy);
    }
    // --- Y 方向 ---
    if (dy != 0.0) {
        double ny = g_posY + dy;
        int cx = (int)g_posX;
        int cy = (int)(ny + (dy > 0 ? PLAYER_RADIUS : -PLAYER_RADIUS));
        if (IsWalkable(cx, cy)) g_posY = ny;
        else                    Interact(cx, cy);
    }
}

// 旋轉 dir 和 plane 兩個向量（2D 旋轉矩陣）
//   x' = x*cos - y*sin
//   y' = x*sin + y*cos
// s 傳 +ROT_SIN 是右轉，傳 -ROT_SIN 是左轉
static void Rotate(double c, double s)
{
    double oldDirX = g_dirX;
    g_dirX = g_dirX * c - g_dirY * s;
    g_dirY = oldDirX * s + g_dirY * c;

    double oldPlaneX = g_planeX;
    g_planeX = g_planeX * c - g_planeY * s;
    g_planeY = oldPlaneX * s + g_planeY * c;
}

static bool KeyDown(int vk) { return (GetAsyncKeyState(vk) & 0x8000) != 0; }

// 每幀呼叫一次：讀鍵盤 → 更新玩家
static void UpdateGame()
{
    if (g_won) return;

    if (KeyDown('W') || KeyDown(VK_UP))    TryMove( g_dirX * MOVE_SPEED,  g_dirY * MOVE_SPEED);
    if (KeyDown('S') || KeyDown(VK_DOWN))  TryMove(-g_dirX * MOVE_SPEED, -g_dirY * MOVE_SPEED);
    if (KeyDown('A') || KeyDown(VK_LEFT))  Rotate(ROT_COS, -ROT_SIN);
    if (KeyDown('D') || KeyDown(VK_RIGHT)) Rotate(ROT_COS,  ROT_SIN);
}

// ============================================================================
// [4] 繪圖小工具
// ============================================================================

// 把顏色乘上亮度 f（0.0 ~ 1.0），用來做陰影和霧化
static inline uint32_t Shade(uint32_t color, double f)
{
    uint32_t r = (uint32_t)(((color >> 16) & 0xFF) * f);
    uint32_t g = (uint32_t)(((color >>  8) & 0xFF) * f);
    uint32_t b = (uint32_t)(( color        & 0xFF) * f);
    return (r << 16) | (g << 8) | b;
}

static inline void PutPixel(int x, int y, uint32_t color)
{
    if ((unsigned)x < (unsigned)SCREEN_W && (unsigned)y < (unsigned)SCREEN_H)
        g_frame[y * SCREEN_W + x] = color;
}

static void FillRect(int x, int y, int w, int h, uint32_t color)
{
    for (int j = y; j < y + h; j++)
        for (int i = x; i < x + w; i++)
            PutPixel(i, j, color);
}

// 簡單的 DDA 畫線（小地圖畫光線用）
static void DrawLine(int x0, int y0, int x1, int y1, uint32_t color)
{
    int dx = x1 - x0, dy = y1 - y0;
    int steps = abs(dx) > abs(dy) ? abs(dx) : abs(dy);
    if (steps == 0) { PutPixel(x0, y0, color); return; }
    for (int i = 0; i <= steps; i++)
        PutPixel(x0 + dx * i / steps, y0 + dy * i / steps, color);
}

// ============================================================================
// [5] 算圖
// ============================================================================

// 天花板和地板：越靠近地平線越暗，看起來比較有深度
static void RenderBackground()
{
    const int half = SCREEN_H / 2;
    for (int y = 0; y < SCREEN_H; y++) {
        double t = (y < half) ? (double)(half - y) / half      // 天花板
                              : (double)(y - half) / half;     // 地板
        uint32_t base = (y < half) ? 0x404060 : 0x606050;
        uint32_t c = Shade(base, 0.25 + 0.75 * t);
        uint32_t* row = &g_frame[y * SCREEN_W];
        for (int x = 0; x < SCREEN_W; x++) row[x] = c;
    }
}

// 依照牆的種類和貼圖座標 (texX, texY)（各 0~15）回傳顏色
// 貼圖是用程式「算」出來的，不用讀圖檔
static uint32_t WallColor(uint8_t cell, int texX, int texY)
{
    switch (cell) {
    case WALL_BRICK: {
        // 每 4 列一排磚，奇數排錯開半塊；水平與垂直的線是灰色水泥縫
        int row    = texY / 4;
        int offset = (row % 2) * 4;
        bool mortar = (texY % 4 == 0) || (((texX + offset) % 8) == 0);
        return mortar ? 0x9A9A9A : 0xB03A2E;
    }
    case WALL_STONE:
        // 灰色棋盤格
        return ((texX / 4 + texY / 4) % 2) ? 0x787888 : 0x5E5E6E;
    case DOOR:
        // 棕色木門，中間一道縫，右邊一個金色門把
        if (texX == 7 || texX == 8)                 return 0x3A2410;
        if (texX == 12 && (texY == 8 || texY == 9)) return 0xFFD700;
        return 0x8B5A2B;
    case EXIT:
        // 發亮的綠色格子
        return (texX % 4 == 0 || texY % 4 == 0) ? 0x40FF90 : 0x008040;
    case KEY:
        // 金色條紋方塊
        return ((texY / 2) % 2) ? 0xFFD700 : 0xC89B00;
    default:
        return 0xFF00FF;    // 洋紅色 = 出錯了，方便除錯時一眼看出來
    }
}

// Raycasting 核心：螢幕每一欄射一條光線
static void RenderWalls()
{
    for (int x = 0; x < SCREEN_W; x++) {
        // (1) 這一欄在相機平面上的位置：最左 -1，正中間 0，最右 +1
        double cameraX = 2.0 * x / SCREEN_W - 1.0;
        double rayDirX = g_dirX + g_planeX * cameraX;
        double rayDirY = g_dirY + g_planeY * cameraX;

        // (2) 玩家目前在哪一格
        int mapX = (int)g_posX;
        int mapY = (int)g_posY;

        // (3) 光線每跨過一條垂直格線（x 方向）或水平格線（y 方向）要走多遠
        double deltaDistX = (rayDirX == 0.0) ? 1e30 : fabs(1.0 / rayDirX);
        double deltaDistY = (rayDirY == 0.0) ? 1e30 : fabs(1.0 / rayDirY);

        // (4) 往哪個方向走（+1 / -1），以及到「第一條」格線的距離
        int stepX, stepY;
        double sideDistX, sideDistY;
        if (rayDirX < 0) { stepX = -1; sideDistX = (g_posX - mapX) * deltaDistX; }
        else             { stepX =  1; sideDistX = (mapX + 1.0 - g_posX) * deltaDistX; }
        if (rayDirY < 0) { stepY = -1; sideDistY = (g_posY - mapY) * deltaDistY; }
        else             { stepY =  1; sideDistY = (mapY + 1.0 - g_posY) * deltaDistY; }

        // (5) DDA：每次走到「比較近的那條格線」，直到撞到不是空地的格子
        int side = 0;                    // 0 = 撞到垂直面（東西向），1 = 水平面（南北向）
        uint8_t cell = EMPTY;
        for (;;) {
            if (sideDistX < sideDistY) { sideDistX += deltaDistX; mapX += stepX; side = 0; }
            else                       { sideDistY += deltaDistY; mapY += stepY; side = 1; }

            if (mapX < 0 || mapX >= MAP_W || mapY < 0 || mapY >= MAP_H) {
                cell = WALL_STONE;       // 保險：跑出地圖就當成牆
                break;
            }
            cell = g_map[mapY][mapX];
            if (cell != EMPTY) break;
        }

        // (6) 「垂直距離」：到相機平面的距離，而不是到玩家的直線距離
        //     用這個距離算牆高就不會有魚眼效果（不用另外乘 cos 修正）
        double perpDist = (side == 0) ? (sideDistX - deltaDistX)
                                      : (sideDistY - deltaDistY);
        if (perpDist < 1e-4) perpDist = 1e-4;

        // 記錄撞擊點，給小地圖畫光線
        g_hitX[x] = g_posX + perpDist * rayDirX;
        g_hitY[x] = g_posY + perpDist * rayDirY;

        // (7) 牆高 = 螢幕高 / 距離，置中畫
        int lineH = (int)(SCREEN_H / perpDist);
        if (lineH < 1) lineH = 1;
        int top    = SCREEN_H / 2 - lineH / 2;
        int bottom = top + lineH;
        int y0 = top    < 0        ? 0        : top;
        int y1 = bottom > SCREEN_H ? SCREEN_H : bottom;

        // (8) 撞到牆面的哪個位置（0~1），決定貼圖的 x 座標
        double wallX = (side == 0) ? (g_posY + perpDist * rayDirY)
                                   : (g_posX + perpDist * rayDirX);
        wallX -= floor(wallX);
        int texX = (int)(wallX * 16.0);

        // (9) 亮度：越遠越暗（霧化）；南北向的牆面再暗一點，牆角才分得出來
        double light = 1.0 - perpDist / FOG_DIST;
        if (light < 0.2) light = 0.2;
        if (side == 1)   light *= 0.7;

        // (10) 畫這一欄的牆
        for (int y = y0; y < y1; y++) {
            int texY = ((y - top) * 16) / lineH;       // 0~15
            g_frame[y * SCREEN_W + x] = Shade(WallColor(cell, texX, texY), light);
        }
    }
}

// 左上角小地圖：每格 4x4 像素，並畫出玩家視線範圍內的光線
static void RenderMinimap()
{
    const int CS = 4;                    // 每格像素
    const int OX = 4, OY = 4;            // 小地圖左上角位置

    FillRect(OX - 1, OY - 1, MAP_W * CS + 2, MAP_H * CS + 2, 0x000000);   // 黑框

    for (int y = 0; y < MAP_H; y++) {
        for (int x = 0; x < MAP_W; x++) {
            uint32_t c;
            switch (g_map[y][x]) {
            case EMPTY:      c = 0x202020; break;
            case WALL_BRICK: c = 0xB03A2E; break;
            case WALL_STONE: c = 0x787888; break;
            case DOOR:       c = 0x8B5A2B; break;
            case EXIT:       c = 0x40FF90; break;
            case KEY:        c = 0xFFD700; break;
            default:         c = 0xFF00FF; break;
            }
            FillRect(OX + x * CS, OY + y * CS, CS, CS, c);
        }
    }

    // 光線：每 8 欄畫一條，3D 畫面怪怪時看這裡就知道是哪條光線算錯
    int px = OX + (int)(g_posX * CS);
    int py = OY + (int)(g_posY * CS);
    for (int x = 0; x < SCREEN_W; x += 8)
        DrawLine(px, py, OX + (int)(g_hitX[x] * CS), OY + (int)(g_hitY[x] * CS), 0x807830);

    // 玩家（紅點）和面向（白線）
    DrawLine(px, py, px + (int)(g_dirX * 6), py + (int)(g_dirY * 6), 0xFFFFFF);
    FillRect(px - 1, py - 1, 3, 3, 0xFF3030);
}

// 帶黑色陰影的文字，在任何背景上都看得清楚
static void DrawTextShadow(HDC dc, int x, int y, const char* s, COLORREF color)
{
    int len = (int)strlen(s);
    SetTextColor(dc, RGB(0, 0, 0));
    TextOutA(dc, x + 2, y + 2, s, len);
    SetTextColor(dc, color);
    TextOutA(dc, x, y, s, len);
}

// 把像素緩衝區放大貼到視窗，再疊上 HUD 文字
// 流程：緩衝區 → 記憶體 DC（StretchDIBits）→ 寫字 → 一次 BitBlt 到視窗（不閃爍）
static void Present(HWND hwnd)
{
    StretchDIBits(g_memDC, 0, 0, WIN_W, WIN_H, 0, 0, SCREEN_W, SCREEN_H,
                  g_frame, &g_bmi, DIB_RGB_COLORS, SRCCOPY);

    SetBkMode(g_memDC, TRANSPARENT);
    SelectObject(g_memDC, g_font);
    char buf[128];

    // 左下角：鑰匙與計時
    DWORD now = g_won ? g_endTick : GetTickCount();
    double secs = (now - g_startTick) / 1000.0;
    snprintf(buf, sizeof(buf), "KEY: %s    TIME: %.1f s", g_hasKey ? "YES" : "NO", secs);
    DrawTextShadow(g_memDC, 12, WIN_H - 34, buf, g_hasKey ? RGB(255, 215, 0) : RGB(230, 230, 230));

    // 上方中央：暫時訊息（2 秒）
    if (g_message[0] && GetTickCount() - g_msgTick < 2000)
        DrawTextShadow(g_memDC, 220, 12, g_message, RGB(255, 255, 255));

    // 右上角：除錯資訊（Tab 切換）
    if (g_showDebug) {
        double angle = atan2(g_dirY, g_dirX) * 180.0 / 3.14159265358979;
        snprintf(buf, sizeof(buf), "pos (%.2f, %.2f)", g_posX, g_posY);
        DrawTextShadow(g_memDC, WIN_W - 230, 210, buf, RGB(150, 255, 150));
        snprintf(buf, sizeof(buf), "angle %.1f deg", angle);
        DrawTextShadow(g_memDC, WIN_W - 230, 234, buf, RGB(150, 255, 150));
        snprintf(buf, sizeof(buf), "fps %d", g_fps);
        DrawTextShadow(g_memDC, WIN_W - 230, 258, buf, RGB(150, 255, 150));
    }

    // 過關畫面
    if (g_won) {
        snprintf(buf, sizeof(buf), "YOU ESCAPED!  Time: %.1f s", secs);
        DrawTextShadow(g_memDC, WIN_W / 2 - 160, WIN_H / 2 - 20, buf, RGB(64, 255, 144));
        DrawTextShadow(g_memDC, WIN_W / 2 - 110, WIN_H / 2 + 12, "Press R to restart", RGB(255, 255, 255));
    }

    HDC dc = GetDC(hwnd);
    BitBlt(dc, 0, 0, WIN_W, WIN_H, g_memDC, 0, 0, SRCCOPY);
    ReleaseDC(hwnd, dc);
}

// ============================================================================
// [6] 視窗框架（MASM 版這段最死板，照著翻即可）
// ============================================================================
static LRESULT CALLBACK WndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp)
{
    switch (msg) {
    case WM_KEYDOWN:
        if (wp == VK_ESCAPE) DestroyWindow(hwnd);
        if (wp == VK_TAB)    g_showDebug = !g_showDebug;
        if (wp == 'R')       InitGame();
        return 0;
    case WM_PAINT:
        ValidateRect(hwnd, NULL);       // 畫面由主迴圈負責，這裡只要告訴系統「畫好了」
        return 0;
    case WM_DESTROY:
        PostQuitMessage(0);
        return 0;
    }
    return DefWindowProcA(hwnd, msg, wp, lp);
}

int WINAPI WinMain(HINSTANCE hInst, HINSTANCE, LPSTR, int nShow)
{
    // --- 註冊視窗類別 ---
    WNDCLASSEXA wc = {};
    wc.cbSize        = sizeof(wc);
    wc.lpfnWndProc   = WndProc;
    wc.hInstance     = hInst;
    wc.hCursor       = LoadCursor(NULL, IDC_ARROW);
    wc.lpszClassName = "RaycasterWnd";
    RegisterClassExA(&wc);

    // --- 建立視窗：讓「畫面區域」剛好是 WIN_W x WIN_H ---
    DWORD style = WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX;
    RECT r = { 0, 0, WIN_W, WIN_H };
    AdjustWindowRect(&r, style, FALSE);
    HWND hwnd = CreateWindowExA(0, wc.lpszClassName, "ASM Final Project - Raycaster Prototype (C++)",
                                style, CW_USEDEFAULT, CW_USEDEFAULT,
                                r.right - r.left, r.bottom - r.top,
                                NULL, NULL, hInst, NULL);
    ShowWindow(hwnd, nShow);

    // --- 像素緩衝區的格式：32-bit、由上往下（biHeight 負值）---
    g_bmi.bmiHeader.biSize        = sizeof(BITMAPINFOHEADER);
    g_bmi.bmiHeader.biWidth       = SCREEN_W;
    g_bmi.bmiHeader.biHeight      = -SCREEN_H;
    g_bmi.bmiHeader.biPlanes      = 1;
    g_bmi.bmiHeader.biBitCount    = 32;
    g_bmi.bmiHeader.biCompression = BI_RGB;

    // --- 雙緩衝用的記憶體 DC ---
    HDC dc = GetDC(hwnd);
    g_memDC  = CreateCompatibleDC(dc);
    g_memBmp = CreateCompatibleBitmap(dc, WIN_W, WIN_H);
    SelectObject(g_memDC, g_memBmp);
    SetStretchBltMode(g_memDC, COLORONCOLOR);     // 最近鄰放大：快，而且有像素風
    ReleaseDC(hwnd, dc);

    g_font = CreateFontA(22, 0, 0, 0, FW_BOLD, FALSE, FALSE, FALSE, DEFAULT_CHARSET,
                         OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, DEFAULT_QUALITY,
                         FIXED_PITCH | FF_MODERN, "Consolas");

    InitGame();

    // --- 主迴圈：處理訊息 → 更新 → 算圖 → 顯示，約 60 FPS ---
    DWORD lastFrame = GetTickCount();
    DWORD fpsTimer  = lastFrame;
    int   frames    = 0;
    bool  running   = true;

    while (running) {
        MSG msg;
        while (PeekMessageA(&msg, NULL, 0, 0, PM_REMOVE)) {
            if (msg.message == WM_QUIT) running = false;
            TranslateMessage(&msg);
            DispatchMessageA(&msg);
        }
        if (!running) break;

        DWORD now = GetTickCount();
        if (now - lastFrame < 15) { Sleep(1); continue; }   // 15 而非 16：GetTickCount 精度約 15.6 ms   // 還沒到下一幀
        lastFrame = now;

        UpdateGame();
        RenderBackground();
        RenderWalls();
        RenderMinimap();
        Present(hwnd);

        frames++;
        if (now - fpsTimer >= 1000) { g_fps = frames; frames = 0; fpsTimer = now; }
    }

    DeleteObject(g_font);
    DeleteObject(g_memBmp);
    DeleteDC(g_memDC);
    return 0;
}
