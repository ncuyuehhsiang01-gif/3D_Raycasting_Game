TITLE render.asm - 3D rendering: background and raycasting
; =============================================================================
;  render.asm  --  3D rendering: ceiling / floor, raycasting walls
; -----------------------------------------------------------------------------
;  Owner: 賴柏諭
;  C++ prototype (raycaster_v2.cpp): RenderBackground, RenderWalls
;
;  Status:
;      [done] RenderBackground (ceiling and floor fade into fog near the horizon)
;      [done] RenderWalls: CastRay (1)~(6) (DDA finds the wall, fills g_hitX/Y)
;                          DrawColumn (7)~(10) (wall height, texture, N/S shade, fog)
;      Note: until D finishes the textures, g_tex is a magenta checkerboard,
;            so walls look like magenta squares (that's expected)
;
;  How raycasting works (every frame):
;      The screen has SCREEN_W columns. For each column we shoot one ray
;      from the player in some direction.
;      The ray walks through the map one cell at a time (DDA) and stops at
;      the first wall. The distance to that wall decides how tall the wall
;      is in this column: farther = shorter, which is what gives depth.
;      Who does what:
;          RenderWalls  loops over columns, calls the two below, sets FPU rounding
;          CastRay      (1)~(6) ray direction, DDA to find the wall, distance
;          DrawColumn   (7)~(10) wall height, texture coords, shade and fog, draw it
;
;  x87 FPU cheat sheet (only what this file uses):
;      fild n          ; push integer n (ST0 = n)
;      fistp n         ; store ST0 as integer into n and pop (truncates here, see below)
;      fisub n         ; ST0 = ST0 - integer n
;      fidiv n         ; ST0 = ST0 / integer n
;      fimul n         ; ST0 = ST0 * integer n
;      fabs            ; ST0 = |ST0|
;      frndint         ; round ST0 to integer (truncate mode -> floor for positives)
;      fstp st(0)      ; just throw ST0 away (pop what you're done with, keep the stack empty)
;      sign test: fld a / ftst / fnstsw ax / fstp st(0) / sahf, then jb (< 0),
;                 ja (> 0), je (= 0); FSTP doesn't touch AX, so pop first then jump
;      compare:   fld a / fcomp b / fnstsw ax / sahf, then ja / jb / jae / jbe
;
;  Float -> int: RenderWalls switches the FPU to "truncate toward zero" (same as
;                C++ (int)) at the start and restores it at the end, so every
;                FISTP in CastRay / DrawColumn truncates.
;                (same trick as TryMove in game.asm)
;
;  Debugging tips:
;      1. Get step (7) working first with one solid color, check the wall shapes
;      2. Then add texture, shading, fog
;      3. If numbers look wrong, print perpDist and lineH at the same spot in the
;         C++ prototype and compare (e.g. start position facing east, columns 0, 160, 319)
; =============================================================================
INCLUDE raycaster.inc

; procs only used in this file
CastRay     PROTO, colX:DWORD
DrawColumn  PROTO, colX:DWORD

; ============================================================================
.data
; --- float constants for RenderWalls ---
cOne        REAL8 1.0
cTwo        REAL8 2.0
cScreenW    REAL8 320.0                 ; = SCREEN_W
cScreenH    REAL8 200.0                 ; = SCREEN_H
cTexSize    REAL8 64.0                  ; = TEX_SIZE
cFogScale   REAL8 28.444444444444443    ; = 256 / FOG_DIST(9.0), distance * this = fog weight
                                        ;   (prototype uses 15, fog felt too light so we use 9;
                                        ;    smaller = thicker fog)
cHuge       REAL8 1.0e30                ; deltaDist when the ray is parallel to an axis
cTiny       REAL8 1.0e-4                ; lower limit of perpDist, avoids divide by 0
c256        REAL8 256.0                 ; for g_hitX / g_hitY (cells * 256)

; --- ray data for the current column: CastRay fills it, DrawColumn uses it ---
;     (only one column at a time, so plain module variables are enough)
rayDirX     REAL8 0.0                   ; ray direction
rayDirY     REAL8 0.0
deltaDistX  REAL8 0.0                   ; ray length to cross one whole cell in x
deltaDistY  REAL8 0.0
sideDistX   REAL8 0.0                   ; ray length from start to the next x grid line
sideDistY   REAL8 0.0
perpDist    REAL8 0.0                   ; perpendicular distance to the wall (no fisheye)
mapX        SDWORD 0                    ; cell the ray is in right now
mapY        SDWORD 0
stepX       SDWORD 0                    ; +1 or -1, which way the ray steps in x
stepY       SDWORD 0
side        DWORD 0                     ; which wall face we hit (0 = crossed x grid, 1 = crossed y grid)
cell        DWORD 0                     ; type of the cell we hit (1 ~ CELL_MAX)
lineH       SDWORD 0                    ; wall height in pixels
wallTop     SDWORD 0                    ; wall top y before clipping (can be < 0)
drawY0      SDWORD 0                    ; rows we actually draw: [drawY0, drawY1)
drawY1      SDWORD 0

texX        SDWORD 0                    ; texture column (0 ~ 63)
texY        SDWORD 0                    ; texture row (0 ~ 63), also a temp for FIMUL
sideShade   DWORD 0                     ; wall brightness 0~256 (256 = original color)
fogW        DWORD 0                     ; fog weight 0~FOG_MAX
texStep     REAL8 0.0                   ; how much texture y moves per screen pixel (= 64 / lineH)
texPos      REAL8 0.0                   ; current texture y (with fraction)

; --- [extra] presentation toggle 1 (textures OFF): one flat color per wall type ---
;     index = cell - 1 (same colors as the minimap)
flatColors  DWORD 0A84030h              ; CELL_BRICK
            DWORD 06E7284h              ; CELL_STONE
            DWORD 08A5A2Eh              ; CELL_DOOR
            DWORD 040FF90h              ; CELL_EXIT
            DWORD 0FFD040h              ; CELL_KEY

; ============================================================================
.code

;-----------------------------------------------------------------------------
RenderBackground PROC USES ebx esi edi
; Ceiling and floor: near the horizon (far away) fades into fog,
; near the top / bottom edge (close) is the original color.
; Every row is one color, so compute it once and fill the row with REP STOSD.
;-----------------------------------------------------------------------------
    mov  edi, OFFSET g_frame            ; edi -> the current row
    xor  ebx, ebx                       ; ebx = y
RowLoop:
    mov  eax, g_horizon
    cmp  ebx, eax
    jge  IsFloor

    ; ceiling: dist = horizon - y, span = horizon
    mov  esi, CEIL_COLOR
    mov  ecx, eax                       ; ecx = span
    sub  eax, ebx                       ; eax = dist
    jmp  CalcWeight
IsFloor:
    ; floor: dist = y - horizon, span = SCREEN_H - horizon
    mov  esi, FLOOR_COLOR
    mov  ecx, SCREEN_H
    sub  ecx, eax                       ; ecx = span
    mov  eax, ebx
    sub  eax, g_horizon                 ; eax = dist

CalcWeight:
    ; w = 256 - dist * 256 / span, clamped to 0 ~ 256
    cmp  ecx, 1
    jge  SpanOk
    mov  ecx, 1
SpanOk:
    shl  eax, 8
    cdq
    idiv ecx
    mov  edx, 256
    sub  edx, eax
    cmp  edx, 0
    jge  WNotNeg
    xor  edx, edx
WNotNeg:
    cmp  edx, 256
    jle  WOk
    mov  edx, 256
WOk:
    ; [extra] presentation toggle 2 (fog OFF): ceiling / floor keep their own color
    cmp  g_fxFog, 0
    jne  BgFogOn
    xor  edx, edx
BgFogOn:
    INVOKE ColorMix, esi, FOG_COLOR, edx

    mov  ecx, SCREEN_W                  ; same color for the whole row
    rep  stosd

    inc  ebx
    cmp  ebx, SCREEN_H
    jl   RowLoop
    ret
RenderBackground ENDP

;-----------------------------------------------------------------------------
RenderWalls PROC USES ebx
; Raycasting: shoot one ray per screen column, find the wall, get the distance,
; draw that column. Per column: CastRay does (1)~(6), DrawColumn does (7)~(10).
; Params:  none (reads g_posX/Y, g_dirX/Y, g_planeX/Y, g_map, g_horizon, g_tex)
; Returns: nothing (draws into g_frame, fills g_hitX / g_hitY for the minimap)
; When:    every frame after RenderBackground, so walls cover ceiling / floor
;-----------------------------------------------------------------------------
    LOCAL savedCW:WORD, truncCW:WORD

    ; ---- switch FPU rounding mode ----
    ; FISTP rounds to nearest by default, but C++ (int) truncates toward zero,
    ; so switch to truncate mode for the whole thing.
    ; Control word bits 10~11 (RC): 00 = round to nearest, 11 = truncate
    fnstcw savedCW                      ; save the settings
    mov  ax, savedCW
    or   ax, 0C00h                      ; RC = 11b
    mov  truncCW, ax
    fldcw truncCW

    ; ---- left to right: one ray and one wall column per x ----
    xor  ebx, ebx                       ; ebx = x
ColLoop:
    INVOKE CastRay, ebx
    INVOKE DrawColumn, ebx
    inc  ebx
    cmp  ebx, SCREEN_W
    jl   ColLoop

    fldcw savedCW                       ; recover the settings
    ret
RenderWalls ENDP

;-----------------------------------------------------------------------------
CastRay PROC, colX:DWORD
; Steps (1)~(6): ray for screen column colX, use DDA to find the first wall
; Params:  colX = column (0 ~ SCREEN_W-1)
; Returns: nothing; results go to module variables rayDirX/Y, side, cell,
;          perpDist, and to g_hitX[colX], g_hitY[colX]
; Needs:   FPU already in truncate mode (set by RenderWalls)
; C++:     steps (1)~(6) inside the RenderWalls loop
;-----------------------------------------------------------------------------
    ; ---- (1) cameraX = 2*x/W - 1 (-1 = far left, +1 = far right), rayDir = dir + plane*cameraX ----
    ;      dir points straight ahead, plane points right; the further right
    ;      the column, the more the ray leans toward plane
    fild colX
    fmul cTwo
    fdiv cScreenW
    fsub cOne                           ; ST0 = cameraX
    fld  st(0)                          ; copy one for x and y
    fmul g_planeX
    fadd g_dirX
    fstp rayDirX                        ; ST0 = cameraX
    fmul g_planeY
    fadd g_dirY
    fstp rayDirY                        ; stack is empty

    ; ---- (2) the cell we start in (truncate = floor since coords are positive) ----
    fld  g_posX
    fistp mapX
    fld  g_posY
    fistp mapY

    ; ---- (3) deltaDist = |1 / rayDir|: ray length to cross one whole cell ----
    ;      e.g. rayDirX = 0.5 -> to move 1 cell in x, the ray travels 2 units
    fld  rayDirX
    ftst                                ; compare to 0 and store the result in FPU
    fnstsw ax
    fstp st(0)                          ; FSTP doesn't touch AX, pop before jumping
    sahf
    jne  DxNonZero
    fld  cHuge                          ; parallel to y axis: never crosses an x grid line
    jmp  DxStore
DxNonZero:
    fld  cOne
    fdiv rayDirX
    fabs                                ; make sure the distance is positive
DxStore:
    fstp deltaDistX

    ; deltaDistY: same as above
    fld  rayDirY
    ftst
    fnstsw ax
    fstp st(0)
    sahf
    jne  DyNonZero
    fld  cHuge                          ; parallel to x axis: never crosses a y grid line
    jmp  DyStore
DyNonZero:
    fld  cOne
    fdiv rayDirY
    fabs
DyStore:
    fstp deltaDistY

    ; ---- (4) step direction, and distance from start to the first grid line ----
    ;      The player isn't always in the middle of a cell, so the first piece
    ;      isn't a whole cell:
    ;      going negative -> distance to this cell's left (top) edge  = pos - map
    ;      going positive -> distance to this cell's right (bottom) edge = map + 1 - pos
    ;      then multiply by deltaDist to turn it into ray length
    fld  rayDirX
    ftst
    fnstsw ax
    fstp st(0)
    sahf
    jae  XPositive                      ; rayDirX >= 0 (0 counts as positive, like C++)
    mov  stepX, -1                      ; light to (-x) direction (left)
    fld  g_posX                         ; sideDistX = (posX - mapX) * deltaDistX
    fisub mapX
    fmul deltaDistX
    fstp sideDistX
    jmp  XDone
XPositive:
    mov  stepX, 1                       ; light to (+x) direction (right)
    fild mapX                           ; sideDistX = (mapX + 1 - posX) * deltaDistX
    fadd cOne
    fsub g_posX
    fmul deltaDistX
    fstp sideDistX
XDone:

    ; y: same as above (map y points down, so -y is up / north)
    fld  rayDirY
    ftst
    fnstsw ax
    fstp st(0)
    sahf
    jae  YPositive
    mov  stepY, -1                      ; light to (-y) direction (up)
    fld  g_posY                         ; sideDistY = (posY - mapY) * deltaDistY
    fisub mapY
    fmul deltaDistY
    fstp sideDistY
    jmp  YDone
YPositive:
    mov  stepY, 1                       ; light to (+y) direction (down)
    fild mapY                           ; sideDistY = (mapY + 1 - posY) * deltaDistY
    fadd cOne
    fsub g_posY
    fmul deltaDistY
    fstp sideDistY
YDone:

    ; ---- (5) DDA: step one cell toward whichever grid line is closer, until we hit something ----
    ;      sideDistX / Y = ray length to reach the next x / y grid line.
    ;      The smaller one is the line we touch first, so step that way.
    ;      This way every cell the ray passes is checked, so it can't skip through walls.
DdaLoop:
    fld  sideDistX
    fcomp sideDistY                     ; compare and pop out so the stack would be empty
    fnstsw ax
    sahf
    jae  StepAlongY                     ; if sideDistX >= sideDistY then walk toward y
    ; touch x grid first -> cross one block to left/right
    fld  sideDistX
    fadd deltaDistX                     ; next x grid is one block full away again
    fstp sideDistX
    mov  eax, stepX
    add  mapX, eax
    mov  side, 0                        ; hit left/right side of the wall
    jmp  CheckCell
StepAlongY:
    ; touch y grid first -> cross one block to up/down
    fld  sideDistY
    fadd deltaDistY
    fstp sideDistY
    mov  eax, stepY
    add  mapY, eax
    mov  side, 1                        ; hit up/down side of the wall

CheckCell:
    ; check if the ray is out of the map first, then read g_map
    mov  eax, mapX
    cmp  eax, 0
    jl   OutOfMap
    cmp  eax, MAP_W
    jge  OutOfMap
    mov  ecx, mapY
    cmp  ecx, 0
    jl   OutOfMap
    cmp  ecx, MAP_H
    jge  OutOfMap
    imul ecx, MAP_W                     ; g_map[mapY * MAP_W + mapX]
    add  ecx, eax
    movzx eax, g_map[ecx]               ; g_map is BYTE, widen to 32 bits
    cmp  eax, CELL_EMPTY
    je   DdaLoop                        ; empty -> keep walking
    mov  cell, eax                      ; remember the cell type to pick the texture
    jmp  HitFound
OutOfMap:
    mov  cell, CELL_STONE               ; out of map -> treat as stone, so the loop always ends
HitFound:

    ; ---- (6) perpendicular distance = sideDist BEFORE the last step (not ray length, so no fisheye) ----
    ;      The last loop added one extra deltaDist, so take it back to get
    ;      the distance where the ray hit the wall face.
    ;      This distance is measured along dir, so a flat wall in front of
    ;      us is the same distance in every column and its edges stay straight;
    ;      using the real ray length would bend the sides outward (fisheye).
    cmp  side, 0
    jne  PerpFromY
    fld  sideDistX
    fsub deltaDistX
    jmp  PerpClamp
PerpFromY:
    fld  sideDistY
    fsub deltaDistY
PerpClamp:
    fcom cTiny                          ; FCOM doesn't pop, we still need ST0
    fnstsw ax
    sahf
    jae  PerpOk
    fstp st(0)                          ; prevent divide 0
    fld  cTiny
PerpOk:
    fstp perpDist

    ; [extra] z-buffer: remember this column's wall distance, so RenderMonster can
    ;         hide the parts of the monster that are behind a wall
    mov  ecx, colX
    fld  perpDist
    fstp g_zBuffer[ecx*8]

    ; collision point = pos + perpDist * rayDir, saved as cells * 256 for the minimap
    mov  ecx, colX                      ; ecx = array index (4 bytes each)
    fld  perpDist
    fmul rayDirX
    fadd g_posX
    fmul c256
    fistp g_hitX[ecx*4]
    fld  perpDist
    fmul rayDirY
    fadd g_posY
    fmul c256
    fistp g_hitY[ecx*4]
    ret
CastRay ENDP

;-----------------------------------------------------------------------------
DrawColumn PROC USES ebx esi edi, colX:DWORD
; Steps (7)~(10): get the wall height from perpDist, center it on g_horizon,
;                 apply the texture, darken N/S walls, add fog by distance,
;                 and draw column colX
; Params:  colX = column (0 ~ SCREEN_W-1); also reads what CastRay filled:
;          rayDirX/Y, perpDist, side, cell
; Returns: nothing (draws column colX into g_frame)
; Needs:   FPU already in truncate mode (set by RenderWalls)
; C++:     steps (7)~(10) inside the RenderWalls loop
; Registers while drawing pixels in step (10):
;          ebx = pixels left to draw, esi -> top of this texture column,
;          edi -> current pixel in g_frame
;          (all callee-saved, so they survive ColorShade / ColorMix calls)
;-----------------------------------------------------------------------------
    ; ---- (7) lineH = (int)(SCREEN_H / perpDist), at least 1 ----
    ;      1 cell away = full screen height, 2 cells = half... (height is 1 / distance)
    fld  cScreenH
    fdiv perpDist
    fistp lineH                         ; perpDist >= 1e-4, so it fits in 32 bits
    cmp  lineH, 1
    jge  LineHOk
    mov  lineH, 1                       ; at least 1 pixel
LineHOk:

    ; top = horizon - lineH/2, bottom = top + lineH
    ; centered on g_horizon so the wall moves with walking bob
    mov  eax, lineH
    sar  eax, 1                         ; lineH > 0, so SAR is just /2
    mov  edx, g_horizon
    sub  edx, eax
    mov  wallTop, edx                   ; keep the unclipped top for step (10)
    add  edx, lineH                     ; edx = bottom

    ; clip to [0, SCREEN_H) so we never write outside g_frame
    mov  eax, wallTop
    cmp  eax, 0
    jge  Y0Ok
    xor  eax, eax
Y0Ok:
    mov  drawY0, eax
    cmp  edx, SCREEN_H
    jle  Y1Ok
    mov  edx, SCREEN_H
Y1Ok:
    mov  drawY1, edx

    ; ---- (8) wallX = where on the wall face the ray hit (0 ~ 1) -> texture column ----
    ;      side 0 hits an "x = const" face, so along the wall is y; side 1 is the opposite
    ;      e.g. hit at y = 3.25 -> 1/4 across this face -> texture column 16
    fld  perpDist
    cmp  side, 0
    jne  WallAlongX
    fmul rayDirY
    fadd g_posY                         ; wallX = posY + perpDist * rayDirY
    jmp  WallFrac
WallAlongX:
    fmul rayDirX
    fadd g_posX                         ; wallX = posX + perpDist * rayDirX
WallFrac:
    fld  st(0)                          ; copy wallX
    frndint                             ; = floor (truncate mode, coords are positive)
    fsubp st(1), st                     ; keep only the fraction part
    fmul cTexSize
    fistp texX                          ; 0 ~ 63

    ; flip the texture when it would look mirrored, so the door handle stays
    ; on the same side (map y points down, so the rule is the opposite of lodev's)
    cmp  side, 0
    jne  FlipCheckY
    fld  rayDirX
    ftst
    fnstsw ax
    fstp st(0)
    sahf
    jae  FlipDone                       ; flip only if side 0 and rayDirX < 0
    jmp  DoFlip
FlipCheckY:
    ; side 1: check rayDirY
    fld  rayDirY
    ftst
    fnstsw ax
    fstp st(0)
    sahf
    jbe  FlipDone                       ; flip only if side 1 and rayDirY > 0
DoFlip:
    mov  eax, TEX_MASK
    sub  eax, texX
    mov  texX, eax                      ; texX = 63 - texX
FlipDone:

    ; ---- (9) brightness and fog (integer weights 0~256 for ColorShade / ColorMix) ----
    ;      Both are the same for the whole column, so work them out before the
    ;      pixel loop and skip float math inside it
    mov  sideShade, 256
    cmp  side, 1
    jne  ShadeDone
    mov  sideShade, 190                 ; N/S walls a bit darker so corners look 3D
ShadeDone:
    fld  perpDist
    fmul cFogScale                      ; = perpDist / FOG_DIST * 256
    fistp fogW                          ; farther -> more fog
    cmp  fogW, FOG_MAX
    jle  FogDone
    mov  fogW, FOG_MAX                  ; keep a little original color even far away
FogDone:
    ; [extra] presentation toggle 2 (fog OFF): no fog on walls
    cmp  g_fxFog, 0
    jne  FxFogDone
    mov  fogW, 0
FxFogDone:

    ; ---- (10) draw pixel by pixel going down, texture y moves texStep per row ----
    ; texStep = 64 / lineH: the lineH pixels of the wall map onto 64 texture rows
    ;   (wall taller than 64 -> texStep < 1, one texture row covers several pixels)
    ; texPos starts after the clipped-off part: (y0 - top) * texStep
    ;   (when we're close the top gets cut; starting from 0 would squash the texture)
    fld  cTexSize
    fidiv lineH
    fst  texStep                        ; ST0 is still texStep
    mov  eax, drawY0
    sub  eax, wallTop
    mov  texY, eax                      ; borrow texY as a temp for FIMUL
    fimul texY
    fstp texPos                         ; stack is empty

    ; esi -> column texX of this texture (row 0)
    ;   g_tex[((cell-1) * TEX_PIXELS + texX) * 4], then add texY * TEX_SIZE * 4 per row
    mov  eax, cell
    cmp  eax, 1
    jb   BadCell                        ; 0 (empty) has no texture
    cmp  eax, NUM_TEX
    ja   BadCell                        ; more than we have textures: bad map data
    dec  eax                            ; texture number cell - 1
    imul eax, TEX_PIXELS
    add  eax, texX
    lea  esi, g_tex[eax*4]              ; LEA only computes the address, no memory read

    ; edi -> g_frame at row drawY0, column colX: (y * SCREEN_W + x) * 4
    mov  edi, drawY0
    imul edi, SCREEN_W
    add  edi, colX
    shl  edi, 2                         ; * 4 bytes
    add  edi, OFFSET g_frame

    mov  ebx, drawY1
    sub  ebx, drawY0                    ; ebx = how many pixels to draw
    jle  ColDone                        ; nothing on screen (shouldn't happen)
PixLoop:
    ; texture y = (int)texPos, then move texPos down one step
    fld  texPos
    fistp texY                          ; (int)texPos (truncate mode)
    fld  texPos
    fadd texStep
    fstp texPos
    mov  eax, texY
    and  eax, TEX_MASK                  ; just in case: always 0~63, never read outside the texture
    shl  eax, TEX_SHIFT + 2             ; * TEX_SIZE * 4 bytes (go down texY rows)
    mov  eax, [esi + eax]               ; eax = texture color 00RRGGBBh

    ; [extra] presentation toggle 1 (textures OFF): use one flat color for this wall type,
    ;         so the audience can see what raycasting alone looks like
    cmp  g_fxTextures, 0
    jne  FxTexDone
    mov  eax, cell
    mov  eax, flatColors[eax*4 - 4]     ; cell is 1 ~ NUM_TEX here (checked above)
FxTexDone:

    ; shade first, then fog (same order as the C++ prototype)
    cmp  sideShade, 256
    je   NoShade                        ; 256 = original color, skip the call
    INVOKE ColorShade, eax, sideShade
NoShade:
    INVOKE ColorMix, eax, FOG_COLOR, fogW
    mov  [edi], eax                     ; write to screen
    add  edi, SCREEN_W * 4              ; next row
    dec  ebx
    jnz  PixLoop
    jmp  ColDone

BadCell:
    ; unknown cell: paint the whole column magenta so it's easy to spot
    ; (see "Testing" in TASKS.md)
    mov  edi, drawY0                    ; edi -> g_frame at row drawY0, column colX
    imul edi, SCREEN_W
    add  edi, colX
    shl  edi, 2
    add  edi, OFFSET g_frame
    mov  ecx, drawY1
    sub  ecx, drawY0                    ; ecx = how many pixels (no INVOKE here, so ECX is fine)
    jle  ColDone
BadLoop:
    mov  DWORD PTR [edi], COLOR_MAGENTA
    add  edi, SCREEN_W * 4
    dec  ecx
    jnz  BadLoop
ColDone:
    ret
DrawColumn ENDP

END
