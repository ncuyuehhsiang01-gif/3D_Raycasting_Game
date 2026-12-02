// ============================================================================
//  raycaster_v2.cpp  —  3D Raycasting 迷宮逃脫：C++ 原型 v2（畫面美化版）
// ----------------------------------------------------------------------------
//  v2 新增（相對於 raycaster.cpp）：
//    [1] 64x64 程序化貼圖：磚牆、長青苔的石牆、木門、發光出口、金色鑰匙方塊
//        → 程式啟動時算好存進陣列，算圖時只要「查表」
//    [2] 有顏色的霧：遠處融進深藍灰色，而不是單純變黑
//    [3] 暗角（vignette）：畫面中央亮、四周暗，像拿著手電筒
//    [4] 走路晃動（head bob）：前進後退時地平線上下晃動
//    [5] 事件閃光：撿鑰匙閃金光、開門閃白光、過關閃綠光
//
//  對組合語言友善的設計：
//    - 所有顏色混合都用「整數權重 0~256」再右移 8 位元，不需要浮點
//    - 貼圖、暗角、晃動量都在初始化時算好存成表格，執行時只查表
//
//  注意：一個專案只能有一個 WinMain。
//        把這個檔案加進專案後，要把舊的 raycaster.cpp「從組建排除」。
//
//  操作：W/S 或 ↑/↓ 前進後退，A/D 或 ←/→ 轉向
//        Tab 切換除錯資訊，R 重新開始，Esc 離開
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
static const int SCREEN_W = 320;               // 內部算圖解析度
static const int SCREEN_H = 200;
static const int SCALE    = 3;                 // 視窗 960x600
static const int WIN_W    = SCREEN_W * SCALE;
static const int WIN_H    = SCREEN_H * SCALE;

static const int MAP_W = 16;
static const int MAP_H = 16;

static const double MOVE_SPEED    = 0.06;
static const double ROT_SPEED     = 0.045;
static const double PLAYER_RADIUS = 0.2;
static const double FOV_PLANE     = 0.66;

static const double ROT_COS = cos(ROT_SPEED);  // MASM 版：直接寫死在 .data
static const double ROT_SIN = sin(ROT_SPEED);

// --- 貼圖 ---
static const int TEX_SIZE = 64;                // 貼圖 64x64（必須是 2 的次方，才能用 AND 取座標）
static const int TEX_MASK = TEX_SIZE - 1;
static const int NUM_TEX  = 5;

// --- 霧 ---
static const uint32_t FOG_COLOR = 0x1A2238;    // 深藍灰色
static const double   FOG_DIST  = 15.0;        // 距離達到這裡時霧最濃
static const int      FOG_MAX   = 230;         // 霧的最大權重（0~256），不讓牆完全消失

// --- 天花板 / 地板 ---
static const uint32_t CEIL_COLOR  = 0x2E2A3A;
static const uint32_t FLOOR_COLOR = 0x4A4034;

// --- 走路晃動 ---
static const int BOB_STEPS = 32;               // 一個晃動週期的步數
static const int BOB_AMP   = 4;                // 晃動幅度（像素）

enum Cell : uint8_t {
    EMPTY      = 0,
    WALL_BRICK = 1,
    WALL_STONE = 2,
    DOOR       = 3,
    EXIT       = 4,
    KEY        = 5
};

static const char* LEVEL[MAP_H] = {
    "1111111111111111",
    "1000000020000001",
    "1011110020111101",
    "1010000000000101",
    "1010222222220101",
    "1000200000020001",
    "1110200040020111",
    "1000200000020001",
    "1010222232220101",
    "1010000000000101",
    "1011111011111101",
    "1000000010000001",
    "1011101010111101",
    "1000001000100051",
    "1000000000000001",
    "1111111111111111",
};

// ============================================================================
// [2] 全域變數
// ============================================================================
static uint8_t g_map[MAP_H][MAP_W];

static double g_posX, g_posY;
static double g_dirX, g_dirY;
static double g_planeX, g_planeY;

static bool  g_hasKey;
static bool  g_won;
static bool  g_showDebug = true;
static DWORD g_startTick, g_endTick;
static char  g_message[64];
static DWORD g_msgTick;

// 畫面
static uint32_t   g_frame[SCREEN_W * SCREEN_H];
static BITMAPINFO g_bmi;
static HDC        g_memDC;
static HBITMAP    g_memBmp;
static HFONT      g_font;

// 預先算好的表格（MASM 版：放在 .data?，初始化時填）
static uint32_t g_tex[NUM_TEX][TEX_SIZE * TEX_SIZE];   // [1] 貼圖
static uint16_t g_vignette[SCREEN_W * SCREEN_H];       // [3] 每個像素的亮度 0~256
static int      g_bobTable[BOB_STEPS];                 // [4] 晃動量

// 走路晃動
static int g_bobIndex;
static int g_horizon = SCREEN_H / 2;           // 地平線位置（會隨晃動改變）

// 事件閃光
static uint32_t g_flashColor;
static int      g_flashFrames;                 // 剩幾幀
static int      g_flashTotal;                  // 總共幾幀

static double g_hitX[SCREEN_W];
static double g_hitY[SCREEN_W];

static int g_fps;

// ============================================================================
// [3] 顏色工具（全部是整數運算）
// ============================================================================

static inline int Clamp255(int v) { return v < 0 ? 0 : (v > 255 ? 255 : v); }

static inline uint32_t MakeRGB(int r, int g, int b)
{
    return ((uint32_t)Clamp255(r) << 16) | ((uint32_t)Clamp255(g) << 8) | (uint32_t)Clamp255(b);
}

// 亮度：f = 0~256（256 = 原色）
static inline uint32_t ShadeI(uint32_t c, int f)
{
    uint32_t r = (((c >> 16) & 0xFF) * f) >> 8;
    uint32_t g = (((c >>  8) & 0xFF) * f) >> 8;
    uint32_t b = (( c        & 0xFF) * f) >> 8;
    return (r << 16) | (g << 8) | b;
}

// 混合兩色：w = 0 → 全是 a，w = 256 → 全是 b
static inline uint32_t Mix(uint32_t a, uint32_t b, int w)
{
    int ia = 256 - w;
    uint32_t r = ((((a >> 16) & 0xFF) * ia) + (((b >> 16) & 0xFF) * w)) >> 8;
    uint32_t g = ((((a >>  8) & 0xFF) * ia) + (((b >>  8) & 0xFF) * w)) >> 8;
    uint32_t bl = (((a        & 0xFF) * ia) + (( b        & 0xFF) * w)) >> 8;
    return (r << 16) | (g << 8) | bl;
}

// ============================================================================
// [4] 程序化貼圖產生器（只在啟動時執行一次）
// ----------------------------------------------------------------------------
//  用整數雜湊函數產生「假隨機」雜訊：同樣的 (x, y, seed) 永遠得到同樣的值，
//  所以每次啟動貼圖都一樣。MASM 版用 IMUL、XOR、SHR 就能寫出同樣的函數。
// ============================================================================

static inline uint32_t Hash(int x, int y, int seed)
{
    uint32_t h = (uint32_t)x * 374761393u + (uint32_t)y * 668265263u + (uint32_t)seed * 2246822519u;
    h = (h ^ (h >> 13)) * 1274126177u;
    return h ^ (h >> 16);
}

// 回傳 -amp ~ +amp 之間的雜訊
static inline int Noise(int x, int y, int seed, int amp)
{
    return (int)(Hash(x, y, seed) % (uint32_t)(2 * amp + 1)) - amp;
}

// 貼圖 0：紅磚牆（磚塊 32x16，奇數排錯開半塊）
static void GenBrick(uint32_t* t)
{
    for (int y = 0; y < TEX_SIZE; y++) {
        for (int x = 0; x < TEX_SIZE; x++) {
            int row = y / 16;
            int off = (row % 2) * 16;
            int bx  = (x + off) % 32;              // 在這塊磚裡的 x
            int by  = y % 16;                      // 在這塊磚裡的 y
            int id  = (x + off) / 32;              // 這一排的第幾塊磚

            int r, g, b;
            if (by < 2 || bx < 2) {                // 水泥縫
                int n = 140 + Noise(x, y, 1, 14);
                r = n; g = n; b = n - 8;
            } else {
                int v = Noise(id, row, 2, 20);     // 每塊磚顏色稍微不同
                int n = Noise(x, y, 3, 14);        // 每個像素的顆粒感
                r = 160 + v + n;
                g = 58 + v / 2 + n;
                b = 42 + v / 3 + n;
                if (by == 2)  { r += 30; g += 20; b += 15; }   // 上緣受光
                if (bx == 2)  { r += 15; g += 10; b += 8;  }   // 左緣受光
                if (by == 15) { r -= 40; g -= 25; b -= 20; }   // 下緣陰影
                if (bx == 31) { r -= 30; g -= 20; b -= 15; }   // 右緣陰影
            }
            t[y * TEX_SIZE + x] = MakeRGB(r, g, b);
        }
    }
}

// 貼圖 1：石牆（石塊 32x32，下半部長青苔）
static void GenStone(uint32_t* t)
{
    for (int y = 0; y < TEX_SIZE; y++) {
        for (int x = 0; x < TEX_SIZE; x++) {
            int row = y / 32;
            int off = (row % 2) * 16;
            int bx  = (x + off) % 32;
            int by  = y % 32;
            int id  = (x + off) / 32;

            int r, g, b;
            if (bx < 2 || by < 2) {                // 石縫
                int n = Noise(x, y, 4, 6);
                r = 38 + n; g = 40 + n; b = 48 + n;
            } else {
                int v = Noise(id, row, 5, 16);
                int n = Noise(x, y, 6, 10);
                r = 100 + v + n;
                g = 104 + v + n;
                b = 118 + v + n;
                if (by == 2)  { r += 22; g += 22; b += 22; }
                if (bx == 2)  { r += 12; g += 12; b += 12; }
                if (by == 31) { r -= 30; g -= 30; b -= 30; }
                if (bx == 31) { r -= 22; g -= 22; b -= 22; }

                // 青苔：越靠近石塊底部，出現機率越高
                if (by > 22 && (int)(Hash(x, y, 7) % 100) < (by - 22) * 9) {
                    int m = Noise(x, y, 8, 15);
                    r = 55 + m; g = 100 + m; b = 48 + m;
                }
            }
            t[y * TEX_SIZE + x] = MakeRGB(r, g, b);
        }
    }
}

// 貼圖 2：木門（4 片直木板 + 2 條鐵條 + 鉚釘 + 金色門把）
static void GenDoor(uint32_t* t)
{
    for (int y = 0; y < TEX_SIZE; y++) {
        for (int x = 0; x < TEX_SIZE; x++) {
            int plank = x / 16;
            int px    = x % 16;
            int r, g, b;

            if (px == 0) {                         // 木板之間的縫
                r = 32; g = 20; b = 10;
            } else {
                int pv    = Noise(plank, 0, 9, 14);                         // 每片木板色差
                int grain = Noise(x, y / 6, 10, 10) + Noise(x, y, 11, 5);   // 直向木紋
                r = 128 + pv + grain;
                g = 82 + pv * 2 / 3 + grain;
                b = 46 + pv / 2 + grain / 2;
                if (px == 1)  { r += 18; g += 12; b += 6; }
                if (px == 15) { r -= 18; g -= 12; b -= 6; }
            }

            // 鐵條
            bool band = (y >= 8 && y < 13) || (y >= 51 && y < 56);
            if (band) {
                int n = Noise(x, y, 12, 6);
                r = 58 + n; g = 58 + n; b = 64 + n;
                if (y == 8 || y == 51)  { r += 30; g += 30; b += 30; }
                if (y == 12 || y == 55) { r -= 20; g -= 20; b -= 20; }
                if (px == 8 && (y == 10 || y == 53)) { r = 175; g = 175; b = 185; }  // 鉚釘
            }

            // 金色門把
            if (x >= 47 && x <= 52 && y >= 28 && y <= 36) {
                r = 225; g = 172; b = 40;
                if (x == 47 || y == 28) { r = 255; g = 225; b = 110; }
                if (x == 52 || y == 36) { r = 150; g = 105; b = 15; }
            }
            t[y * TEX_SIZE + x] = MakeRGB(r, g, b);
        }
    }
}

// 貼圖 3：出口（深綠面板 + 發光邊框 + 向上箭頭）
static void GenExit(uint32_t* t)
{
    for (int y = 0; y < TEX_SIZE; y++) {
        for (int x = 0; x < TEX_SIZE; x++) {
            int e = x;                             // 離最近邊緣的距離
            if (y < e)                e = y;
            if (TEX_MASK - x < e)     e = TEX_MASK - x;
            if (TEX_MASK - y < e)     e = TEX_MASK - y;

            int n = Noise(x, y, 13, 6);
            int r = 12 + n, g = 42 + n, b = 28 + n;
            if (y % 4 == 0) { g += 14; b += 8; }                       // 掃描線
            if (e < 3)       { r = 70;  g = 255; b = 160; }            // 亮邊框
            else if (e < 7)  { r = 30 + (7 - e) * 8; g = 120 + (7 - e) * 25; b = 70 + (7 - e) * 15; } // 光暈

            // 向上箭頭：三角形 + 箭身
            int dx = abs(x - 32);
            bool head  = (y >= 16 && y < 34 && dx <= (y - 16));
            bool shaft = (y >= 34 && y < 48 && dx <= 5);
            if (head || shaft) { r = 140; g = 255; b = 195; }

            t[y * TEX_SIZE + x] = MakeRGB(r, g, b);
        }
    }
}

// 貼圖 4：金色鑰匙方塊（立體邊框 + 浮雕鑰匙圖案）
static void GenKey(uint32_t* t)
{
    for (int y = 0; y < TEX_SIZE; y++) {
        for (int x = 0; x < TEX_SIZE; x++) {
            int n = Noise(x, y, 14, 10);
            int r = 205 + n, g = 158 + n, b = 25 + n / 2;

            if (x < 3 || y < 3)                      { r = 255; g = 215; b = 80; }   // 左上受光
            if (x > TEX_MASK - 3 || y > TEX_MASK - 3) { r = 135; g = 95;  b = 10; }   // 右下陰影

            // 鑰匙圖案：圓環 + 鑰匙桿 + 兩個齒
            int cx = x - 20, cy = y - 32;
            int d2 = cx * cx + cy * cy;
            bool ring  = (d2 >= 36 && d2 <= 110);
            bool stem  = (x >= 29 && x <= 55 && y >= 30 && y <= 34);
            bool tooth = (x >= 44 && x <= 47 && y >= 35 && y <= 40) ||
                         (x >= 51 && x <= 54 && y >= 35 && y <= 43);
            if (ring || stem || tooth) { r = 115; g = 78; b = 5; }

            t[y * TEX_SIZE + x] = MakeRGB(r, g, b);
        }
    }
}

// 暗角表：中央亮度 256，四角約 90
static void GenVignette()
{
    for (int y = 0; y < SCREEN_H; y++) {
        for (int x = 0; x < SCREEN_W; x++) {
            double dx = (x - SCREEN_W / 2) / (SCREEN_W / 2.0);
            double dy = (y - SCREEN_H / 2) / (SCREEN_H / 2.0);
            double d2 = dx * dx * 0.85 + dy * dy;
            double b  = 1.0 - 0.5 * d2;
            if (b < 0.35) b = 0.35;
            g_vignette[y * SCREEN_W + x] = (uint16_t)(b * 256);
        }
    }
}

// 晃動表：一個週期的正弦波
static void GenBobTable()
{
    for (int i = 0; i < BOB_STEPS; i++)
        g_bobTable[i] = (int)lround(sin(2.0 * 3.14159265358979 * i / BOB_STEPS) * BOB_AMP);
}

// 啟動時呼叫一次：產生所有表格
static void InitTables()
{
    GenBrick(g_tex[WALL_BRICK - 1]);
    GenStone(g_tex[WALL_STONE - 1]);
    GenDoor (g_tex[DOOR       - 1]);
    GenExit (g_tex[EXIT       - 1]);
    GenKey  (g_tex[KEY        - 1]);
    GenVignette();
    GenBobTable();
}

// ============================================================================
// [5] 遊戲邏輯
// ============================================================================

static void SetMessage(const char* text)
{
    snprintf(g_message, sizeof(g_message), "%s", text);
    g_msgTick = GetTickCount();
}

// 觸發畫面閃光
static void Flash(uint32_t color, int frames)
{
    g_flashColor  = color;
    g_flashFrames = frames;
    g_flashTotal  = frames;
}

static void InitGame()
{
    for (int y = 0; y < MAP_H; y++)
        for (int x = 0; x < MAP_W; x++)
            g_map[y][x] = (uint8_t)(LEVEL[y][x] - '0');

    g_posX   = 1.5;  g_posY   = 1.5;
    g_dirX   = 1.0;  g_dirY   = 0.0;
    g_planeX = 0.0;  g_planeY = FOV_PLANE;

    g_hasKey      = false;
    g_won         = false;
    g_startTick   = GetTickCount();
    g_endTick     = 0;
    g_bobIndex    = 0;
    g_flashFrames = 0;
    SetMessage("Find the KEY, open the DOOR, reach the EXIT!");
}

static bool IsWalkable(int cx, int cy)
{
    if (cx < 0 || cx >= MAP_W || cy < 0 || cy >= MAP_H) return false;
    return g_map[cy][cx] == EMPTY;
}

static void Interact(int cx, int cy)
{
    if (cx < 0 || cx >= MAP_W || cy < 0 || cy >= MAP_H) return;

    switch (g_map[cy][cx]) {
    case KEY:
        g_map[cy][cx] = EMPTY;
        g_hasKey = true;
        SetMessage("Got the KEY! Now find the door.");
        Flash(0xFFD040, 24);                   // 金光
        break;
    case DOOR:
        if (g_hasKey) {
            g_map[cy][cx] = EMPTY;
            SetMessage("The door is open!");
            Flash(0xFFFFFF, 14);               // 白光
        } else {
            SetMessage("The door is locked. You need a key.");
        }
        break;
    case EXIT:
        if (!g_won) {
            g_won = true;
            g_endTick = GetTickCount();
            Flash(0x40FF90, 40);               // 綠光
        }
        break;
    default:
        break;
    }
}

static void TryMove(double dx, double dy)
{
    if (dx != 0.0) {
        double nx = g_posX + dx;
        int cx = (int)(nx + (dx > 0 ? PLAYER_RADIUS : -PLAYER_RADIUS));
        int cy = (int)g_posY;
        if (IsWalkable(cx, cy)) g_posX = nx;
        else                    Interact(cx, cy);
    }
    if (dy != 0.0) {
        double ny = g_posY + dy;
        int cx = (int)g_posX;
        int cy = (int)(ny + (dy > 0 ? PLAYER_RADIUS : -PLAYER_RADIUS));
        if (IsWalkable(cx, cy)) g_posY = ny;
        else                    Interact(cx, cy);
    }
}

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

static void UpdateGame()
{
    // 閃光每幀遞減（過關後也要繼續淡出）
    if (g_flashFrames > 0) g_flashFrames--;

    if (!g_won) {
        double oldX = g_posX, oldY = g_posY;

        if (KeyDown('W') || KeyDown(VK_UP))    TryMove( g_dirX * MOVE_SPEED,  g_dirY * MOVE_SPEED);
        if (KeyDown('S') || KeyDown(VK_DOWN))  TryMove(-g_dirX * MOVE_SPEED, -g_dirY * MOVE_SPEED);
        if (KeyDown('A') || KeyDown(VK_LEFT))  Rotate(ROT_COS, -ROT_SIN);
        if (KeyDown('D') || KeyDown(VK_RIGHT)) Rotate(ROT_COS,  ROT_SIN);

        // [4] 走路晃動：有移動就往前推一格；停下來時，繼續推到「波形回到 0」為止，
        //     這樣畫面才不會停在半空中
        bool moved = (g_posX != oldX) || (g_posY != oldY);
        if (moved || (g_bobIndex % (BOB_STEPS / 2)) != 0)
            g_bobIndex = (g_bobIndex + 1) % BOB_STEPS;
    }

    g_horizon = SCREEN_H / 2 + g_bobTable[g_bobIndex];
}

// ============================================================================
// [6] 繪圖小工具
// ============================================================================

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

static void DrawLine(int x0, int y0, int x1, int y1, uint32_t color)
{
    int dx = x1 - x0, dy = y1 - y0;
    int steps = abs(dx) > abs(dy) ? abs(dx) : abs(dy);
    if (steps == 0) { PutPixel(x0, y0, color); return; }
    for (int i = 0; i <= steps; i++)
        PutPixel(x0 + dx * i / steps, y0 + dy * i / steps, color);
}

// ============================================================================
// [7] 算圖
// ============================================================================

// 天花板與地板：靠近地平線（遠處）融進霧色，靠近畫面上下緣（近處）是原色
static void RenderBackground()
{
    for (int y = 0; y < SCREEN_H; y++) {
        uint32_t base;
        int dist, span;
        if (y < g_horizon) { base = CEIL_COLOR;  dist = g_horizon - y; span = g_horizon; }
        else               { base = FLOOR_COLOR; dist = y - g_horizon; span = SCREEN_H - g_horizon; }
        if (span < 1) span = 1;

        int w = 256 - dist * 256 / span;       // 地平線 256（全霧），邊緣 0（原色）
        if (w < 0)   w = 0;
        if (w > 256) w = 256;
        uint32_t c = Mix(base, FOG_COLOR, w);

        uint32_t* row = &g_frame[y * SCREEN_W];
        for (int x = 0; x < SCREEN_W; x++) row[x] = c;
    }
}

static void RenderWalls()
{
    for (int x = 0; x < SCREEN_W; x++) {
        // (1) 光線方向
        double cameraX = 2.0 * x / SCREEN_W - 1.0;
        double rayDirX = g_dirX + g_planeX * cameraX;
        double rayDirY = g_dirY + g_planeY * cameraX;

        // (2)(3)(4) DDA 初始值
        int mapX = (int)g_posX;
        int mapY = (int)g_posY;
        double deltaDistX = (rayDirX == 0.0) ? 1e30 : fabs(1.0 / rayDirX);
        double deltaDistY = (rayDirY == 0.0) ? 1e30 : fabs(1.0 / rayDirY);

        int stepX, stepY;
        double sideDistX, sideDistY;
        if (rayDirX < 0) { stepX = -1; sideDistX = (g_posX - mapX) * deltaDistX; }
        else             { stepX =  1; sideDistX = (mapX + 1.0 - g_posX) * deltaDistX; }
        if (rayDirY < 0) { stepY = -1; sideDistY = (g_posY - mapY) * deltaDistY; }
        else             { stepY =  1; sideDistY = (mapY + 1.0 - g_posY) * deltaDistY; }

        // (5) DDA 找牆
        int side = 0;
        uint8_t cell = EMPTY;
        for (;;) {
            if (sideDistX < sideDistY) { sideDistX += deltaDistX; mapX += stepX; side = 0; }
            else                       { sideDistY += deltaDistY; mapY += stepY; side = 1; }

            if (mapX < 0 || mapX >= MAP_W || mapY < 0 || mapY >= MAP_H) { cell = WALL_STONE; break; }
            cell = g_map[mapY][mapX];
            if (cell != EMPTY) break;
        }

        // (6) 垂直距離（沒有魚眼）
        double perpDist = (side == 0) ? (sideDistX - deltaDistX) : (sideDistY - deltaDistY);
        if (perpDist < 1e-4) perpDist = 1e-4;

        g_hitX[x] = g_posX + perpDist * rayDirX;
        g_hitY[x] = g_posY + perpDist * rayDirY;

        // (7) 牆高，以「會晃動的地平線」為中心
        int lineH = (int)(SCREEN_H / perpDist);
        if (lineH < 1) lineH = 1;
        int top    = g_horizon - lineH / 2;
        int bottom = top + lineH;
        int y0 = top    < 0        ? 0        : top;
        int y1 = bottom > SCREEN_H ? SCREEN_H : bottom;

        // (8) 貼圖 x 座標
        double wallX = (side == 0) ? (g_posY + perpDist * rayDirY)
                                   : (g_posX + perpDist * rayDirX);
        wallX -= floor(wallX);
        int texX = (int)(wallX * TEX_SIZE);
        // 從某些方向看牆時貼圖會左右相反，這裡翻回來（門把才會在同一邊）
        // 注意：我們的地圖 y 軸朝下，所以條件和一般 y 軸朝上的教學（例如 lodev）相反
        if (side == 0 && rayDirX < 0) texX = TEX_MASK - texX;
        if (side == 1 && rayDirY > 0) texX = TEX_MASK - texX;

        // (9) 亮度與霧（整數權重）
        int sideShade = (side == 1) ? 190 : 256;            // 南北向牆面暗一點
        int fogW = (int)(perpDist / FOG_DIST * 256);
        if (fogW > FOG_MAX) fogW = FOG_MAX;

        // (10) 畫這一欄：貼圖 y 每往下一個像素前進 step
        const uint32_t* tex = g_tex[cell - 1];
        double step   = (double)TEX_SIZE / lineH;
        double texPos = (y0 - top) * step;
        for (int y = y0; y < y1; y++) {
            int texY = (int)texPos & TEX_MASK;
            texPos += step;
            uint32_t c = tex[texY * TEX_SIZE + texX];
            c = ShadeI(c, sideShade);
            c = Mix(c, FOG_COLOR, fogW);
            g_frame[y * SCREEN_W + x] = c;
        }
    }
}

// 後製：[3] 暗角 + [5] 閃光，一次掃過整個畫面
static void PostProcess()
{
    int flashW = 0;
    if (g_flashFrames > 0 && g_flashTotal > 0)
        flashW = 120 * g_flashFrames / g_flashTotal;     // 最亮約 47%，再逐幀淡出

    for (int i = 0; i < SCREEN_W * SCREEN_H; i++) {
        uint32_t c = ShadeI(g_frame[i], g_vignette[i]);
        if (flashW) c = Mix(c, g_flashColor, flashW);
        g_frame[i] = c;
    }
}

// 小地圖（畫在後製之後，才不會被暗角弄暗）
static void RenderMinimap()
{
    const int CS = 4;
    const int OX = 4, OY = 4;

    FillRect(OX - 1, OY - 1, MAP_W * CS + 2, MAP_H * CS + 2, 0x000000);

    for (int y = 0; y < MAP_H; y++) {
        for (int x = 0; x < MAP_W; x++) {
            uint32_t c;
            switch (g_map[y][x]) {
            case EMPTY:      c = 0x1C1C24; break;
            case WALL_BRICK: c = 0xA84030; break;
            case WALL_STONE: c = 0x6E7284; break;
            case DOOR:       c = 0x8A5A2E; break;
            case EXIT:       c = 0x40FF90; break;
            case KEY:        c = 0xFFD040; break;
            default:         c = 0xFF00FF; break;
            }
            FillRect(OX + x * CS, OY + y * CS, CS, CS, c);
        }
    }

    int px = OX + (int)(g_posX * CS);
    int py = OY + (int)(g_posY * CS);
    for (int x = 0; x < SCREEN_W; x += 8)
        DrawLine(px, py, OX + (int)(g_hitX[x] * CS), OY + (int)(g_hitY[x] * CS), 0x807830);

    DrawLine(px, py, px + (int)(g_dirX * 6), py + (int)(g_dirY * 6), 0xFFFFFF);
    FillRect(px - 1, py - 1, 3, 3, 0xFF3030);
}

static void DrawTextShadow(HDC dc, int x, int y, const char* s, COLORREF color)
{
    int len = (int)strlen(s);
    SetTextColor(dc, RGB(0, 0, 0));
    TextOutA(dc, x + 2, y + 2, s, len);
    SetTextColor(dc, color);
    TextOutA(dc, x, y, s, len);
}

static void Present(HWND hwnd)
{
    StretchDIBits(g_memDC, 0, 0, WIN_W, WIN_H, 0, 0, SCREEN_W, SCREEN_H,
                  g_frame, &g_bmi, DIB_RGB_COLORS, SRCCOPY);

    SetBkMode(g_memDC, TRANSPARENT);
    SelectObject(g_memDC, g_font);
    char buf[128];

    DWORD now = g_won ? g_endTick : GetTickCount();
    double secs = (now - g_startTick) / 1000.0;
    snprintf(buf, sizeof(buf), "KEY: %s    TIME: %.1f s", g_hasKey ? "YES" : "NO", secs);
    DrawTextShadow(g_memDC, 12, WIN_H - 34, buf, g_hasKey ? RGB(255, 215, 0) : RGB(230, 230, 230));

    if (g_message[0] && GetTickCount() - g_msgTick < 2000)
        DrawTextShadow(g_memDC, 220, 12, g_message, RGB(255, 255, 255));

    if (g_showDebug) {
        double angle = atan2(g_dirY, g_dirX) * 180.0 / 3.14159265358979;
        snprintf(buf, sizeof(buf), "pos (%.2f, %.2f)", g_posX, g_posY);
        DrawTextShadow(g_memDC, WIN_W - 230, 210, buf, RGB(150, 255, 150));
        snprintf(buf, sizeof(buf), "angle %.1f deg", angle);
        DrawTextShadow(g_memDC, WIN_W - 230, 234, buf, RGB(150, 255, 150));
        snprintf(buf, sizeof(buf), "fps %d", g_fps);
        DrawTextShadow(g_memDC, WIN_W - 230, 258, buf, RGB(150, 255, 150));
    }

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
// [8] 視窗框架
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
        ValidateRect(hwnd, NULL);
        return 0;
    case WM_DESTROY:
        PostQuitMessage(0);
        return 0;
    }
    return DefWindowProcA(hwnd, msg, wp, lp);
}

int WINAPI WinMain(HINSTANCE hInst, HINSTANCE, LPSTR, int nShow)
{
    WNDCLASSEXA wc = {};
    wc.cbSize        = sizeof(wc);
    wc.lpfnWndProc   = WndProc;
    wc.hInstance     = hInst;
    wc.hCursor       = LoadCursor(NULL, IDC_ARROW);
    wc.lpszClassName = "RaycasterWndV2";
    RegisterClassExA(&wc);

    DWORD style = WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX;
    RECT r = { 0, 0, WIN_W, WIN_H };
    AdjustWindowRect(&r, style, FALSE);
    HWND hwnd = CreateWindowExA(0, wc.lpszClassName, "ASM Final Project - Raycaster Prototype v2 (C++)",
                                style, CW_USEDEFAULT, CW_USEDEFAULT,
                                r.right - r.left, r.bottom - r.top,
                                NULL, NULL, hInst, NULL);
    ShowWindow(hwnd, nShow);

    g_bmi.bmiHeader.biSize        = sizeof(BITMAPINFOHEADER);
    g_bmi.bmiHeader.biWidth       = SCREEN_W;
    g_bmi.bmiHeader.biHeight      = -SCREEN_H;
    g_bmi.bmiHeader.biPlanes      = 1;
    g_bmi.bmiHeader.biBitCount    = 32;
    g_bmi.bmiHeader.biCompression = BI_RGB;

    HDC dc = GetDC(hwnd);
    g_memDC  = CreateCompatibleDC(dc);
    g_memBmp = CreateCompatibleBitmap(dc, WIN_W, WIN_H);
    SelectObject(g_memDC, g_memBmp);
    SetStretchBltMode(g_memDC, COLORONCOLOR);
    ReleaseDC(hwnd, dc);

    g_font = CreateFontA(22, 0, 0, 0, FW_BOLD, FALSE, FALSE, FALSE, DEFAULT_CHARSET,
                         OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, DEFAULT_QUALITY,
                         FIXED_PITCH | FF_MODERN, "Consolas");

    InitTables();          // 貼圖、暗角、晃動表（只做一次）
    InitGame();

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
        if (now - lastFrame < 15) { Sleep(1); continue; }   // 15 而非 16：GetTickCount 精度約 15.6 ms
        lastFrame = now;

        UpdateGame();
        RenderBackground();
        RenderWalls();
        PostProcess();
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
