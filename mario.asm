; =============================================================================
; MARIO.ASM  —  Super Mario Bros Clone  (COAL Semester Project EL-2003)
; =============================================================================
; Assembler : NASM (supports NASM 0.98 in DOSBox and modern NASM)
; Target    : 16-bit Real-Mode .COM   (ORG 100h)
; Platform  : DOSBox
; Video     : VGA Mode 13h  320x200, 256 colours
;
; Build (inside DOSBox):
;   nasm\nasm.exe -f bin mario.asm -o mario.com
; Run:
;   mario
;
; Compliance with Project Document EL2003:
;   * Section 5.1: Small Mario (HP=1) & Super Mario (HP=2)
;   * Section 5.2: Jump physics, variable jump, gravity, momentum, boundaries
;   * Section 5.3: Camera follows Mario, never scrolls back left, left invisible wall
;   * Section 5.4: Scoring (coins=200, stomps=100/200/400/..., shell kick=400,
;                  shell kill=500, brick=50, mushroom=1000, flag=height bonus)
;   * Section 5.5: Goomba (slow, flat on stomp), Koopa (faster, ledge turn, shell),
;                  Shell kicking (+400, 8-frame grace, kills enemies, stops on stomp)
;   * Section 5.6: AABB collision, stomp vs side hit, invulnerability blink
;   * Section 5.7: Health loss (Super->Small with 2s invuln, Small->Die)
;   * Section 5.8: 3 Lives, death animation (hop & fall), Game Over
;   * Section 5.9: '?' block coins, '?' block mushroom, breakable bricks
;   * Section 5.10: 300 second clock countdown
;   * Section 5.11: Flag pole win sequence and time bonus
;   * Section 5.12: Title, Play, Pause, Dying, Win, Done, GameOver, Exit states
;   * Section 5.14: HUD with Score, Coins, World, Time, Lives, and HP Hearts
;   * Pure 8086 compatible: all conditional jumps strictly short (no out of range)
; =============================================================================

    BITS 16
    ORG  100h

    jmp  _main

; =============================================================================
; CONSTANTS
; =============================================================================

SCREEN_W    equ 320
SCREEN_H    equ 200
TILE_SZ     equ 16
MAP_COLS    equ 60
MAP_ROWS    equ 12
LVL_W       equ 960         ; 60 * 16 pixels
HUD_H       equ 16

; Fixed-point velocity: 4 bits subpixel fraction (>> 4 = pixels/frame)
VEL_SHIFT   equ 4

; Mario physics constants (in 1/16th pixels per frame)
WALK_ACCEL  equ 2           ; 0.125 px/frame
FRICTION    equ 2           ; 0.125 px/frame
MAX_WALK    equ 24          ; 1.5 px/frame
MAX_RUN     equ 40          ; 2.5 px/frame
GRAVITY     equ 4           ; 0.25 px/frame
JUMP_VEL    equ -88         ; -5.5 px/frame (~3.8 tiles high)
JUMP_CUT    equ -32         ; -2.0 px/frame cutoff on key release
MAX_FALL    equ 64          ; 4.0 px/frame terminal velocity
STOMP_BNC   equ -48         ; -3.0 px/frame bounce after stomp

; Enemy velocities
GOOMBA_SPD  equ 8           ; 0.5 px/frame
KOOPA_SPD   equ 12          ; 0.75 px/frame
SHELL_SPD   equ 48          ; 3.0 px/frame
MUSH_SPD    equ 16          ; 1.0 px/frame

GROUND_Y    equ 160         ; Mario standing feet Y

; Tile IDs
TILE_SKY    equ 0
TILE_GND    equ 1
TILE_BRICK  equ 2
TILE_QCOIN  equ 3
TILE_QMUSH  equ 4
TILE_EMPTY  equ 5
TILE_PIPE   equ 7
TILE_STAIR  equ 8
TILE_FLAG   equ 9
TILE_COIN   equ 11

; VGA colours
COL_BLACK   equ 0
COL_SKY     equ 1
COL_WHITE   equ 15
COL_RED     equ 12
COL_GREEN   equ 10
COL_YELLOW  equ 14
COL_BROWN   equ 6
COL_GRAY    equ 7
COL_SKIN    equ 57
COL_LTBLUE  equ 3

; Entity types
ET_GOOMBA   equ 1
ET_KOOPA    equ 2

; Entity states
ES_ALIVE    equ 0
ES_FLAT     equ 1
ES_STILL    equ 2
ES_SLIDE    equ 3
ES_DEAD     equ 4

; Entity table entry (16 bytes):
;  +0  type    (byte)  ET_*
;  +1  state   (byte)  ES_*
;  +2  ex      (word)  world-x in pixels
;  +4  ey      (word)  world-y (feet) in pixels
;  +6  evx     (word)  velocity x (in 1/16ths)
;  +8  evy     (word)  velocity y (in 1/16ths)
; +10  dir     (byte)  0=right, 1=left
; +11  timer   (byte)  flat countdown / shell grace timer
; +12  active  (byte)  1=active, 0=free
; +13  pad     (3 bytes)
ENT_SZ      equ 16
MAX_ENT     equ 12

; Hero forms
MS_SMALL    equ 0           ; HP = 1
MS_SUPER    equ 1           ; HP = 2

; Game states
GS_TITLE    equ 0
GS_PLAY     equ 1
GS_PAUSE    equ 2
GS_DYING    equ 3
GS_WIN      equ 4
GS_DONE     equ 5
GS_OVER     equ 6
GS_EXIT     equ 7

; Scancodes
SC_LEFT     equ 4Bh
SC_RIGHT    equ 4Dh
SC_UP       equ 48h
SC_DOWN     equ 50h
SC_SPACE    equ 39h
SC_Z        equ 2Ch
SC_X        equ 2Dh
SC_SHIFT    equ 2Ah
SC_P        equ 19h
SC_ENTER    equ 1Ch
SC_ESC      equ 01h

; =============================================================================
; DATA SECTION
; =============================================================================

gstate      dw GS_TITLE

; Mario state
mx          dw 32           ; world X (pixels)
my          dw GROUND_Y     ; world Y / feet (pixels)
mvx         dw 0            ; velocity X (1/16ths px/frame)
mvy         dw 0            ; velocity Y (1/16ths px/frame)
mform       db MS_SMALL     ; 0=Small (HP 1), 1=Super (HP 2)
mdir        db 0            ; 0=facing right, 1=facing left
mon_gnd     db 1            ; 1 if standing on solid ground
mjump       db 0            ; 1 if jumping this air-time
jump_prev   db 0            ; 1 if jump key was held in previous frame
minvuln     dw 0            ; invulnerability frame counter
mlives      db 3            ; 3 starting lives
mdtimer     dw 0            ; death animation timer

; World and score
score_lo    dw 0            ; 32-bit score low word
score_hi    dw 0            ; 32-bit score high word
coins       dw 0            ; coin counter
timeleft    dw 300          ; seconds remaining (starts at 300)
cam_x       dw 0            ; camera left world-x

; System timer counters
tickcnt     dw 0            ; ISR 08h increment counter
sec_acc     dw 0            ; frame counter for 1 second clock decrement

; Frame buffer segment
fb_seg      dw 0

; Saved interrupt vectors
old08_off   dw 0
old08_seg   dw 0
old09_off   dw 0
old09_seg   dw 0

; Keyboard state table (128 bytes, 1=pressed, 0=released)
keytbl      times 128 db 0

; Stomp chain index and score table
schainx     db 0
wintimer    dw 0
stomp_scores dw 100, 200, 400, 500, 800, 1000, 2000, 4000, 5000, 8000, 0

; Power-up Mushroom
mush_on     db 0
mush_x      dw 0
mush_y      dw 0
mush_vx     dw MUSH_SPD
mush_vy     dw 0

; Render scratch variables
rcol        db COL_WHITE
decbuf      db '000000', 0

dtm_scol    db 0
dtm_xoff    dw 0

; =============================================================================
; LEVEL MAP  (60 cols x 12 rows, row-major)
; Row 0: HUD (sky)
; Row 1: Sky
; Row 2: Sky, coins, flagpole top
; Row 3: Bricks, ?-blocks, coin, flagpole
; Row 4: Bricks, flagpole
; Row 5: ?-mushroom, flagpole
; Row 6: Sky, flagpole
; Row 7: Tall pipes, stairs, flagpole
; Row 8: Pipes, stairs, flagpole
; Row 9: Pipes, stairs, flagpole
; Row 10: Ground with pits at cols 12-13 and 30-32
; Row 11: Ground
; =============================================================================
lvlmap:
; Row 0 (HUD)
db 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0
; Row 1
db 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0
; Row 2 (coins & flag top)
db 0,0,0,0,0,0,0,0,0,11,11,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,9
; Row 3 (bricks & ? blocks)
db 0,0,0,0,0,0,0,0,0,0,11,0,0,0,0,0,3,3,3,0, 0,0,2,2,2,0,0,4,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,9
; Row 4
db 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,2,2,2,2,0,0,0,0, 0,0,0,0,0,0,0,0,0,9
; Row 5 (? mush block)
db 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,4,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,9
; Row 6
db 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,9
; Row 7 (pipes, stairs, flag)
db 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,7, 7,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,8,0,0,0,9
; Row 8
db 0,0,0,0,0,7,7,0,0,0, 0,0,0,0,0,0,0,0,0,7, 7,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,8,8,0,0,9
; Row 9
db 0,0,0,0,0,7,7,0,0,0, 0,0,0,0,0,0,0,0,0,7, 7,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,8,8,8,0,9
; Row 10 (ground with 2 pits)
db 1,1,1,1,1,1,1,1,1,1, 1,1,0,0,1,1,1,1,1,1, 1,1,1,1,1,1,1,1,1,1, 0,0,0,1,1,1,1,1,1,1, 1,1,1,1,1,1,1,1,1,1, 1,1,1,1,1,1,1,1,1,1
; Row 11 (ground)
db 1,1,1,1,1,1,1,1,1,1, 1,1,0,0,1,1,1,1,1,1, 1,1,1,1,1,1,1,1,1,1, 0,0,0,1,1,1,1,1,1,1, 1,1,1,1,1,1,1,1,1,1, 1,1,1,1,1,1,1,1,1,1

; Original copy of level map to restore on restart
lvlmap_orig:
db 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0
db 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0
db 0,0,0,0,0,0,0,0,0,11,11,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,9
db 0,0,0,0,0,0,0,0,0,0,11,0,0,0,0,0,3,3,3,0, 0,0,2,2,2,0,0,4,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,9
db 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,2,2,2,2,0,0,0,0, 0,0,0,0,0,0,0,0,0,9
db 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,4,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,9
db 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,9
db 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,7, 7,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,8,0,0,0,9
db 0,0,0,0,0,7,7,0,0,0, 0,0,0,0,0,0,0,0,0,7, 7,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,8,8,0,0,9
db 0,0,0,0,0,7,7,0,0,0, 0,0,0,0,0,0,0,0,0,7, 7,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,8,8,8,0,9
db 1,1,1,1,1,1,1,1,1,1, 1,1,0,0,1,1,1,1,1,1, 1,1,1,1,1,1,1,1,1,1, 0,0,0,1,1,1,1,1,1,1, 1,1,1,1,1,1,1,1,1,1, 1,1,1,1,1,1,1,1,1,1
db 1,1,1,1,1,1,1,1,1,1, 1,1,0,0,1,1,1,1,1,1, 1,1,1,1,1,1,1,1,1,1, 0,0,0,1,1,1,1,1,1,1, 1,1,1,1,1,1,1,1,1,1, 1,1,1,1,1,1,1,1,1,1

; =============================================================================
; INITIAL ENEMY SPAWN DATA
; 6 initial enemies (Goombas and Koopas)
; =============================================================================
ient_cnt    dw 6
ient_data:
    db ET_GOOMBA, (160 & 0FFh),(160 >> 8), (GROUND_Y & 0FFh),(GROUND_Y >> 8)
    db ET_GOOMBA, (240 & 0FFh),(240 >> 8), (GROUND_Y & 0FFh),(GROUND_Y >> 8)
    db ET_KOOPA,  (290 & 0FFh),(290 >> 8), (GROUND_Y & 0FFh),(GROUND_Y >> 8)
    db ET_GOOMBA, (400 & 0FFh),(400 >> 8), (GROUND_Y & 0FFh),(GROUND_Y >> 8)
    db ET_KOOPA,  (470 & 0FFh),(470 >> 8), (GROUND_Y & 0FFh),(GROUND_Y >> 8)
    db ET_GOOMBA, (530 & 0FFh),(530 >> 8), (GROUND_Y & 0FFh),(GROUND_Y >> 8)

; =============================================================================
; ENTITY TABLE
; =============================================================================
enttbl      times (MAX_ENT * ENT_SZ) db 0

; =============================================================================
; TEXT STRINGS
; =============================================================================
s_score     db 'SCORE', 0
s_world     db 'WORLD 1-1', 0
s_time      db 'TIME', 0
s_coin      db 'COIN', 0
s_m         db 'M', 0
s_x         db 'X', 0
s_hp        db 'HP', 0
s_title1    db 'SUPER MARIO BROS', 0
s_title2    db 'COAL SEMESTER PROJECT EL-2003', 0
s_press     db 'PRESS ENTER TO PLAY', 0
s_paused    db 'PAUSED  (P TO RESUME)', 0
s_gameover  db 'GAME OVER', 0
s_complete  db 'LEVEL COMPLETE!', 0
s_youwin    db 'YOU WIN!', 0
s_esc       db 'ESC-QUIT', 0

; =============================================================================
; 8x8 FONT (ASCII 32..90: space to Z)
; =============================================================================
font:
db 00h,00h,00h,00h,00h,00h,00h,00h  ; 32 ' '
db 18h,18h,18h,18h,00h,00h,18h,00h  ; 33 '!'
db 00h,00h,00h,00h,00h,00h,00h,00h  ; 34 '"'
db 00h,00h,00h,00h,00h,00h,00h,00h  ; 35 '#'
db 00h,00h,00h,00h,00h,00h,00h,00h  ; 36 '$'
db 00h,00h,00h,00h,00h,00h,00h,00h  ; 37 '%'
db 00h,00h,00h,00h,00h,00h,00h,00h  ; 38 '&'
db 00h,00h,00h,00h,00h,00h,00h,00h  ; 39 '''
db 00h,00h,00h,00h,00h,00h,00h,00h  ; 40 '('
db 00h,00h,00h,00h,00h,00h,00h,00h  ; 41 ')'
db 00h,00h,00h,00h,00h,00h,00h,00h  ; 42 '*'
db 00h,18h,18h,7Eh,18h,18h,00h,00h  ; 43 '+'
db 00h,00h,00h,00h,00h,30h,10h,00h  ; 44 ','
db 00h,00h,00h,7Eh,00h,00h,00h,00h  ; 45 '-'
db 00h,00h,00h,00h,00h,18h,18h,00h  ; 46 '.'
db 02h,04h,08h,10h,20h,40h,00h,00h  ; 47 '/'
db 3Ch,66h,6Eh,76h,66h,66h,3Ch,00h  ; 48 '0'
db 18h,38h,18h,18h,18h,18h,7Eh,00h  ; 49 '1'
db 3Ch,66h,06h,0Ch,18h,30h,7Eh,00h  ; 50 '2'
db 3Ch,66h,06h,1Ch,06h,66h,3Ch,00h  ; 51 '3'
db 06h,0Eh,1Eh,36h,7Fh,06h,06h,00h  ; 52 '4'
db 7Eh,60h,7Ch,06h,06h,66h,3Ch,00h  ; 53 '5'
db 1Ch,30h,60h,7Ch,66h,66h,3Ch,00h  ; 54 '6'
db 7Eh,66h,0Ch,18h,18h,18h,18h,00h  ; 55 '7'
db 3Ch,66h,66h,3Ch,66h,66h,3Ch,00h  ; 56 '8'
db 3Ch,66h,66h,3Eh,06h,0Ch,38h,00h  ; 57 '9'
db 00h,18h,18h,00h,18h,18h,00h,00h  ; 58 ':'
db 00h,00h,00h,00h,00h,00h,00h,00h  ; 59 ';'
db 00h,00h,00h,00h,00h,00h,00h,00h  ; 60 '<'
db 00h,00h,7Eh,00h,7Eh,00h,00h,00h  ; 61 '='
db 00h,00h,00h,00h,00h,00h,00h,00h  ; 62 '>'
db 3Ch,66h,06h,0Ch,18h,00h,18h,00h  ; 63 '?'
db 00h,00h,00h,00h,00h,00h,00h,00h  ; 64 '@'
db 18h,3Ch,66h,7Eh,66h,66h,66h,00h  ; 65 'A'
db 7Ch,66h,66h,7Ch,66h,66h,7Ch,00h  ; 66 'B'
db 3Ch,66h,60h,60h,60h,66h,3Ch,00h  ; 67 'C'
db 78h,6Ch,66h,66h,66h,6Ch,78h,00h  ; 68 'D'
db 7Eh,60h,60h,7Ch,60h,60h,7Eh,00h  ; 69 'E'
db 7Eh,60h,60h,7Ch,60h,60h,60h,00h  ; 70 'F'
db 3Ch,66h,60h,6Eh,66h,66h,3Eh,00h  ; 71 'G'
db 66h,66h,66h,7Eh,66h,66h,66h,00h  ; 72 'H'
db 3Ch,18h,18h,18h,18h,18h,3Ch,00h  ; 73 'I'
db 1Eh,0Ch,0Ch,0Ch,0Ch,6Ch,38h,00h  ; 74 'J'
db 66h,6Ch,78h,70h,78h,6Ch,66h,00h  ; 75 'K'
db 60h,60h,60h,60h,60h,60h,7Eh,00h  ; 76 'L'
db 63h,77h,7Fh,6Bh,63h,63h,63h,00h  ; 77 'M'
db 66h,76h,7Eh,7Eh,6Eh,66h,66h,00h  ; 78 'N'
db 3Ch,66h,66h,66h,66h,66h,3Ch,00h  ; 79 'O'
db 7Ch,66h,66h,7Ch,60h,60h,60h,00h  ; 80 'P'
db 3Ch,66h,66h,66h,76h,3Ch,0Eh,00h  ; 81 'Q'
db 7Ch,66h,66h,7Ch,78h,6Ch,66h,00h  ; 82 'R'
db 3Ch,66h,60h,3Ch,06h,66h,3Ch,00h  ; 83 'S'
db 7Eh,18h,18h,18h,18h,18h,18h,00h  ; 84 'T'
db 66h,66h,66h,66h,66h,66h,3Ch,00h  ; 85 'U'
db 66h,66h,66h,66h,66h,3Ch,18h,00h  ; 86 'V'
db 63h,63h,6Bh,7Fh,77h,63h,63h,00h  ; 87 'W'
db 66h,66h,3Ch,18h,3Ch,66h,66h,00h  ; 88 'X'
db 66h,66h,66h,3Ch,18h,18h,18h,00h  ; 89 'Y'
db 7Eh,06h,0Ch,18h,30h,60h,7Eh,00h  ; 90 'Z'

; =============================================================================
; INTERRUPT PROCEDURES
; =============================================================================

; -----------------------------------------------------------------------------
; isr09 — Keyboard hardware interrupt handler (INT 09h)
; -----------------------------------------------------------------------------
isr09:
    push ax
    push bx
    push ds
    mov  ax, cs
    mov  ds, ax
    in   al, 60h            ; read scan code
    cmp  al, 0E0h           ; ignore E0 extended prefix
    je   .i09_ack
    xor  bx, bx
    mov  bl, al
    and  bx, 7Fh
    test al, 80h            ; bit 7 set = key release
    jnz  .i09_rel
    mov  byte [keytbl+bx], 1
    jmp  .i09_ack
.i09_rel:
    mov  byte [keytbl+bx], 0
.i09_ack:
    in   al, 61h            ; keyboard acknowledge
    mov  ah, al
    or   al, 80h
    out  61h, al
    xchg ah, al
    out  61h, al
    mov  al, 20h            ; EOI to 8259 PIC
    out  20h, al
    pop  ds
    pop  bx
    pop  ax
    iret

; -----------------------------------------------------------------------------
; isr08 — Timer hardware interrupt handler (INT 08h)
; -----------------------------------------------------------------------------
isr08:
    push ax
    push ds
    mov  ax, cs
    mov  ds, ax
    inc  word [tickcnt]
    pop  ds
    pop  ax
    jmp  far [cs:old08_off]

; -----------------------------------------------------------------------------
; install_isrs — hook timer and keyboard interrupts
; -----------------------------------------------------------------------------
install_isrs:
    ; save + set INT 08h
    mov  ah, 35h
    mov  al, 08h
    int  21h
    mov  [old08_off], bx
    mov  [old08_seg], es
    push ds
    push cs
    pop  ds
    mov  ah, 25h
    mov  al, 08h
    mov  dx, isr08
    int  21h
    pop  ds

    ; save + set INT 09h
    mov  ah, 35h
    mov  al, 09h
    int  21h
    mov  [old09_off], bx
    mov  [old09_seg], es
    push ds
    push cs
    pop  ds
    mov  ah, 25h
    mov  al, 09h
    mov  dx, isr09
    int  21h
    pop  ds
    ret

; -----------------------------------------------------------------------------
; restore_isrs — restore original vectors
; -----------------------------------------------------------------------------
restore_isrs:
    push ds
    lds  dx, [cs:old08_off]
    mov  ah, 25h
    mov  al, 08h
    int  21h
    lds  dx, [cs:old09_off]
    mov  ah, 25h
    mov  al, 09h
    int  21h
    pop  ds
    ret

; =============================================================================
; GRAPHICS AND MEMORY PROCEDURES
; =============================================================================

; -----------------------------------------------------------------------------
; alloc_fb — release excess DOS memory and allocate 64,000 byte frame buffer
; -----------------------------------------------------------------------------
alloc_fb:
    push es
    push cs
    pop  es
    mov  ah, 4Ah            ; shrink COM block to 64KB (1000h paragraphs)
    mov  bx, 1000h
    int  21h
    pop  es

    mov  ah, 48h            ; allocate 4000 paragraphs (64,000 bytes)
    mov  bx, 4000
    int  21h
    jnc  .afb_ok
    mov  ax, 0A000h         ; fallback: direct video RAM if allocation fails
.afb_ok:
    mov  [fb_seg], ax
    ret

; -----------------------------------------------------------------------------
; set_vga13 / set_text
; -----------------------------------------------------------------------------
set_vga13:
    mov  ax, 0013h
    int  10h
    ret
set_text:
    mov  ax, 0003h
    int  10h
    ret

; -----------------------------------------------------------------------------
; clear_fb — clear frame buffer with sky colour
; -----------------------------------------------------------------------------
clear_fb:
    mov  es, [fb_seg]
    xor  di, di
    mov  al, COL_SKY
    mov  ah, al
    mov  cx, 32000
    rep  stosw
    ret

; -----------------------------------------------------------------------------
; flip_fb — blit back buffer to VGA video memory (0A000h)
; -----------------------------------------------------------------------------
flip_fb:
    mov  ax, [fb_seg]
    cmp  ax, 0A000h
    je   .ffb_done
    push ds
    mov  ds, ax
    xor  si, si
    mov  ax, 0A000h
    mov  es, ax
    xor  di, di
    mov  cx, 32000
    rep  movsw
    pop  ds
.ffb_done:
    ret

; -----------------------------------------------------------------------------
; wait_retrace — sync with VGA vertical blank
; -----------------------------------------------------------------------------
wait_retrace:
    mov  dx, 03DAh
.wr_wait_end:
    in   al, dx
    test al, 8
    jnz  .wr_wait_end
.wr_wait_start:
    in   al, dx
    test al, 8
    jz   .wr_wait_start
    ret

; -----------------------------------------------------------------------------
; fill_rect — render filled rectangle into frame buffer
; Inputs: AX=x, BX=y, CX=w, DX=h, [rcol]=colour
; -----------------------------------------------------------------------------
fill_rect:
    cmp  cx, 0
    jle  .fr_early
    cmp  dx, 0
    jle  .fr_early
    cmp  ax, SCREEN_W
    jge  .fr_early
    cmp  bx, SCREEN_H
    jl   .fr_start
.fr_early:
    ret
.fr_start:
    push bp
    push si
    push di
    mov  si, dx             ; SI = rows left
    mov  bp, cx             ; BP = width
    mov  dl, [rcol]         ; DL = colour
.fr_row:
    cmp  si, 0
    jle  .fr_done
    cmp  bx, SCREEN_H
    jge  .fr_done
    cmp  bx, 0
    jl   .fr_next

    ; horizontal clipping
    push ax
    push bp
    cmp  ax, 0
    jge  .fr_left_ok
    add  bp, ax
    xor  ax, ax
    cmp  bp, 0
    jle  .fr_hskip
.fr_left_ok:
    mov  cx, ax
    add  cx, bp
    cmp  cx, SCREEN_W
    jle  .fr_right_ok
    mov  bp, SCREEN_W
    sub  bp, ax
    cmp  bp, 0
    jle  .fr_hskip
.fr_right_ok:
    push ax
    push dx
    mov  ax, bx
    mov  dx, 320
    mul  dx
    pop  dx
    pop  cx
    add  ax, cx
    mov  di, ax
    mov  es, [fb_seg]
    mov  al, dl
    mov  cx, bp
    rep  stosb
    pop  bp
    pop  ax
    jmp  .fr_next
.fr_hskip:
    pop  bp
    pop  ax
.fr_next:
    inc  bx
    dec  si
    jmp  .fr_row
.fr_done:
    pop  di
    pop  si
    pop  bp
    ret

; -----------------------------------------------------------------------------
; draw_char — render one 8x8 character (AL) at (BX=x, DX=y)
; -----------------------------------------------------------------------------
draw_char:
    cmp  al, 32
    jb   .dc_quit
    cmp  al, 90
    jbe  .dc_ok
.dc_quit:
    ret
.dc_ok:
    push bx
    push dx
    push cx
    push si
    push di
    push bp
    sub  al, 32
    xor  ah, ah
    shl  ax, 3
    lea  si, [font]
    add  si, ax
    mov  bp, bx
    mov  cx, 8
.dc_row:
    lodsb
    cmp  dx, SCREEN_H
    jge  .dc_done
    cmp  dx, 0
    jl   .dc_skiprow
    push cx
    mov  cl, 8
    mov  bx, bp
.dc_px:
    test al, 80h
    jz   .dc_nopx
    cmp  bx, 0
    jl   .dc_nopx
    cmp  bx, SCREEN_W
    jge  .dc_nopx
    push ax
    push bx
    push dx
    mov  ax, dx
    mov  di, 320
    mul  di
    pop  dx
    add  ax, bx
    mov  di, ax
    mov  al, [rcol]
    mov  es, [fb_seg]
    mov  [es:di], al
    pop  bx
    pop  ax
.dc_nopx:
    shl  al, 1
    inc  bx
    dec  cl
    jnz  .dc_px
    pop  cx
.dc_skiprow:
    inc  dx
    dec  cx
    jnz  .dc_row
.dc_done:
    pop  bp
    pop  di
    pop  si
    pop  cx
    pop  dx
    pop  bx
    ret

; -----------------------------------------------------------------------------
; draw_str — render null-terminated string at SI, (BX=x, DX=y)
; -----------------------------------------------------------------------------
draw_str:
.ds_loop:
    lodsb
    test al, al
    jz   .ds_done
    cmp  al, 32
    jb   .ds_adv
    cmp  al, 90
    ja   .ds_adv
    call draw_char
.ds_adv:
    add  bx, 8
    jmp  .ds_loop
.ds_done:
    ret

; -----------------------------------------------------------------------------
; draw_dec — render 6-digit decimal number AX at (BX=x, DX=y)
; -----------------------------------------------------------------------------
draw_dec:
    push ax
    push bx
    push cx
    push dx
    push si
    lea  si, [decbuf+5]
    mov  cx, 6
.dd_cvt:
    xor  dx, dx
    push bx
    mov  bx, 10
    div  bx
    pop  bx
    add  dl, '0'
    mov  [si], dl
    dec  si
    loop .dd_cvt
    pop  si
    pop  dx
    pop  cx
    pop  bx
    pop  ax
    push bx
    push dx
    push si
    lea  si, [decbuf]
    call draw_str
    pop  si
    pop  dx
    pop  bx
    ret

; -----------------------------------------------------------------------------
; draw_centred — render string SI centred horizontally at Y=DX
; -----------------------------------------------------------------------------
draw_centred:
    push si
    push si
    xor  cx, cx
.dc2_len:
    lodsb
    test al, al
    jz   .dc2_got_len
    inc  cx
    jmp  .dc2_len
.dc2_got_len:
    pop  si
    shl  cx, 3
    mov  bx, SCREEN_W
    sub  bx, cx
    sar  bx, 1
    cmp  bx, 0
    jge  .dc2_ok
    xor  bx, bx
.dc2_ok:
    call draw_str
    pop  si
    ret

; -----------------------------------------------------------------------------
; add_score — add AX to 32-bit score (capped at 999,999)
; -----------------------------------------------------------------------------
add_score:
    xor  dx, dx
    add  [score_lo], ax
    adc  [score_hi], dx
    cmp  word [score_hi], 15
    jl   .as_ok
    jg   .as_cap
    cmp  word [score_lo], 16959
    jle  .as_ok
.as_cap:
    mov  word [score_hi], 15
    mov  word [score_lo], 16959
.as_ok:
    ret

; -----------------------------------------------------------------------------
; key_held — test if scancode AL is pressed (ZF=0 if held, ZF=1 if not)
; -----------------------------------------------------------------------------
key_held:
    push bx
    xor  bx, bx
    mov  bl, al
    and  bx, 7Fh
    cmp  byte [keytbl+bx], 0
    pop  bx
    ret

; -----------------------------------------------------------------------------
; tile_at — get tile ID at (BL=col, BH=row), returns AL
; -----------------------------------------------------------------------------
tile_at:
    push cx
    push si
    cmp  bh, MAP_ROWS
    jae  .ta_sky
    cmp  bl, MAP_COLS
    jae  .ta_sky
    xor  ax, ax
    mov  al, bh
    mov  cx, MAP_COLS
    mul  cx
    xor  cx, cx
    mov  cl, bl
    add  ax, cx
    lea  si, [lvlmap]
    add  si, ax
    mov  al, [si]
    pop  si
    pop  cx
    ret
.ta_sky:
    mov  al, TILE_SKY
    pop  si
    pop  cx
    ret

; -----------------------------------------------------------------------------
; set_tile — set tile ID AL at (BL=col, BH=row)
; -----------------------------------------------------------------------------
set_tile:
    push cx
    push si
    push ax
    cmp  bh, MAP_ROWS
    jae  .st_skip
    cmp  bl, MAP_COLS
    jae  .st_skip
    xor  ax, ax
    mov  al, bh
    mov  cx, MAP_COLS
    mul  cx
    xor  cx, cx
    mov  cl, bl
    add  ax, cx
    lea  si, [lvlmap]
    add  si, ax
    pop  ax
    mov  [si], al
    pop  si
    pop  cx
    ret
.st_skip:
    pop  ax
    pop  si
    pop  cx
    ret

; -----------------------------------------------------------------------------
; is_solid — test if tile AL is solid (ZF=0 solid, ZF=1 passable)
; -----------------------------------------------------------------------------
is_solid:
    cmp  al, TILE_SKY
    je   .is_pass
    cmp  al, TILE_COIN
    je   .is_pass
    cmp  al, TILE_FLAG
    je   .is_pass
    or   al, 1
    test al, al
    ret
.is_pass:
    cmp  al, al
    ret

; =============================================================================
; GAME LOGIC PROCEDURES
; =============================================================================

; -----------------------------------------------------------------------------
; init_level — reset level map, Mario, camera, enemies
; -----------------------------------------------------------------------------
init_level:
    ; restore original level map with REP MOVSB
    push ds
    push es
    push cs
    pop  ds
    push cs
    pop  es
    lea  si, [lvlmap_orig]
    lea  di, [lvlmap]
    mov  cx, MAP_COLS * MAP_ROWS
    rep  movsb
    pop  es
    pop  ds

    ; reset Mario
    mov  word [mx], 32
    mov  word [my], GROUND_Y
    mov  word [mvx], 0
    mov  word [mvy], 0
    mov  byte [mform], MS_SMALL
    mov  byte [mdir], 0
    mov  byte [mon_gnd], 1
    mov  byte [mjump], 0
    mov  byte [jump_prev], 0
    mov  word [minvuln], 0
    mov  word [mdtimer], 0
    mov  word [cam_x], 0
    mov  word [timeleft], 300
    mov  word [sec_acc], 0
    mov  byte [schainx], 0
    mov  byte [mush_on], 0
    mov  word [wintimer], 0

    ; clear entity table
    lea  di, [enttbl]
    xor  ax, ax
    mov  cx, MAX_ENT * ENT_SZ
    rep  stosb

    ; spawn initial enemies
    mov  cx, [ient_cnt]
    lea  si, [ient_data]
    lea  di, [enttbl]
.il_loop:
    lodsb
    mov  [di+0], al         ; type
    mov  byte [di+1], ES_ALIVE
    lodsb
    mov  [di+2], al         ; wx lo
    lodsb
    mov  [di+3], al         ; wx hi
    lodsb
    mov  [di+4], al         ; wy lo
    lodsb
    mov  [di+5], al         ; wy hi
    mov  al, [di+0]
    cmp  al, ET_KOOPA
    jne  .il_gspd
    mov  word [di+6], -KOOPA_SPD
    mov  byte [di+10], 1
    jmp  .il_common
.il_gspd:
    mov  word [di+6], -GOOMBA_SPD
    mov  byte [di+10], 1
.il_common:
    mov  word [di+8], 0
    mov  byte [di+11], 0
    mov  byte [di+12], 1    ; active
    add  di, ENT_SZ
    dec  cx
    jnz  .il_loop
    ret

; -----------------------------------------------------------------------------
; update_mario — process Mario's controls, jumping, gravity, world bounds
; -----------------------------------------------------------------------------
update_mario:
    ; determine max run / walk speed
    mov  bx, MAX_WALK
    mov  al, SC_SHIFT
    call key_held
    jnz  .um_run
    mov  al, SC_X
    call key_held
    jnz  .um_run
    jmp  .um_horiz
.um_run:
    mov  bx, MAX_RUN

.um_horiz:
    ; RIGHT ARROW
    mov  al, SC_RIGHT
    call key_held
    jz   .um_no_right
    mov  ax, [mvx]
    add  ax, WALK_ACCEL
    cmp  ax, bx
    jle  .um_rok
    mov  ax, bx
.um_rok:
    mov  [mvx], ax
    mov  byte [mdir], 0
.um_no_right:

    ; LEFT ARROW
    mov  al, SC_LEFT
    call key_held
    jz   .um_no_left
    mov  ax, [mvx]
    sub  ax, WALK_ACCEL
    neg  bx
    cmp  ax, bx
    jge  .um_lok
    mov  ax, bx
.um_lok:
    neg  bx
    mov  [mvx], ax
    mov  byte [mdir], 1
.um_no_left:

    ; FRICTION (when neither arrow key is pressed)
    xor  bx, bx
    mov  al, SC_LEFT
    call key_held
    jz   .um_lchk
    mov  bx, 1
.um_lchk:
    mov  al, SC_RIGHT
    call key_held
    jz   .um_rchk
    mov  bx, 1
.um_rchk:
    test bx, bx
    jnz  .um_fric_done
    mov  ax, [mvx]
    cmp  ax, 0
    je   .um_fric_done
    jg   .um_fric_pos
    add  ax, FRICTION
    jns  .um_fric_zero
    jmp  .um_fric_set
.um_fric_pos:
    sub  ax, FRICTION
    jns  .um_fric_set
.um_fric_zero:
    xor  ax, ax
.um_fric_set:
    mov  [mvx], ax
.um_fric_done:

    ; JUMP CONTROL (Space or Z or Up)
    xor  cx, cx
    mov  al, SC_SPACE
    call key_held
    jnz  .um_jkey_down
    mov  al, SC_Z
    call key_held
    jnz  .um_jkey_down
    mov  al, SC_UP
    call key_held
    jnz  .um_jkey_down
    jmp  .um_jkey_up

.um_jkey_down:
    mov  cl, 1
.um_jkey_up:
    cmp  cl, 0
    jne  .um_jpressed
    ; key is released: reset edge-trigger tracker
    mov  byte [jump_prev], 0
    jmp  .um_var_jump

.um_jpressed:
    ; key is currently down: only trigger on fresh press!
    cmp  byte [jump_prev], 0
    jne  .um_var_jump
    mov  byte [jump_prev], 1
    ; only jump if standing on solid ground!
    cmp  byte [mon_gnd], 1
    jne  .um_var_jump
    mov  word [mvy], JUMP_VEL
    mov  byte [mon_gnd], 0
    mov  byte [mjump], 1
    jmp  .um_jump_done

.um_var_jump:
    ; variable jump: if Space released while rising, cut off velocity
    cmp  byte [mjump], 1
    jne  .um_jump_done
    cmp  word [mvy], 0
    jge  .um_jump_done
    cmp  byte [jump_prev], 1
    je   .um_jump_done
    cmp  word [mvy], JUMP_CUT
    jge  .um_jump_done
    mov  word [mvy], JUMP_CUT
.um_jump_done:

    ; GRAVITY
    cmp  byte [mon_gnd], 1
    je   .um_on_ground
    mov  ax, [mvy]
    add  ax, GRAVITY
    cmp  ax, MAX_FALL
    jle  .um_gok
    mov  ax, MAX_FALL
.um_gok:
    mov  [mvy], ax
    jmp  .um_apply_v

.um_on_ground:
    mov  byte [mjump], 0
    mov  word [mvy], 0

.um_apply_v:
    ; apply horizontal velocity
    mov  ax, [mvx]
    sar  ax, VEL_SHIFT
    add  [mx], ax

    ; clamp to camera left (invisible wall) and world right
    mov  ax, [cam_x]
    cmp  [mx], ax
    jge  .um_lwall_ok
    mov  [mx], ax
    mov  word [mvx], 0
.um_lwall_ok:
    cmp  word [mx], LVL_W - 16
    jle  .um_rwall_ok
    mov  word [mx], LVL_W - 16
    mov  word [mvx], 0
.um_rwall_ok:

    ; apply vertical velocity
    mov  ax, [mvy]
    sar  ax, VEL_SHIFT
    add  [my], ax

    ; clamp head to top of screen below HUD
    mov  cx, 16
    cmp  byte [mform], MS_SUPER
    jne  .um_top_h
    mov  cx, 32
.um_top_h:
    mov  ax, [my]
    sub  ax, cx
    cmp  ax, HUD_H
    jge  .um_head_ok
    mov  ax, HUD_H
    add  ax, cx
    mov  [my], ax
    cmp  word [mvy], 0
    jge  .um_head_ok
    mov  word [mvy], 0
.um_head_ok:
    mov  byte [mon_gnd], 0  ; reset; tile collision will set if on floor
    ret

; -----------------------------------------------------------------------------
; mario_tcol — Mario collision with tilemap (floor, ceiling, walls)
; -----------------------------------------------------------------------------
mario_tcol:
    mov  cx, 16
    cmp  byte [mform], MS_SUPER
    jne  .mt_h_ok
    mov  cx, 32
.mt_h_ok:

    ; FLOOR CHECK
    mov  ax, [my]
    xor  dx, dx
    mov  bx, TILE_SZ
    div  bx
    mov  bh, al             ; BH = row of feet

    ; left foot
    mov  ax, [mx]
    add  ax, 2
    xor  dx, dx
    div  bx
    mov  bl, al
    call tile_at
    call is_solid
    jnz  .mt_fl_snap
    ; right foot
    mov  ax, [mx]
    add  ax, 13
    xor  dx, dx
    div  bx
    mov  bl, al
    call tile_at
    call is_solid
    jz   .mt_no_floor

.mt_fl_snap:
    cmp  word [mvy], 0
    jl   .mt_no_floor       ; rising: don't snap to floor
    xor  ax, ax
    mov  al, bh
    mov  bx, TILE_SZ
    mul  bx
    mov  [my], ax           ; snap feet to top of tile
    mov  byte [mon_gnd], 1
    mov  word [mvy], 0
    mov  byte [schainx], 0  ; landing resets stomp chain

    ; check centre foot tile for coin or flag
    mov  ax, [mx]
    add  ax, 8
    xor  dx, dx
    mov  bx, TILE_SZ
    div  bx
    mov  bl, al
    call tile_at
    cmp  al, TILE_COIN
    jne  .mt_nfc
    push ax
    mov  al, TILE_SKY
    call set_tile
    inc  word [coins]
    mov  ax, 200
    call add_score
    pop  ax
.mt_nfc:
    cmp  al, TILE_FLAG
    jne  .mt_no_floor
    mov  word [gstate], GS_WIN
    mov  word [wintimer], 0
.mt_no_floor:

    ; CEILING CHECK
    mov  ax, [my]
    sub  ax, cx             ; head Y
    cmp  ax, 0
    jl   .mt_no_ceil
    xor  dx, dx
    mov  bx, TILE_SZ
    div  bx
    mov  bh, al             ; head row

    mov  ax, [mx]
    add  ax, 8
    xor  dx, dx
    div  bx
    mov  bl, al             ; head col
    call tile_at
    call is_solid
    jz   .mt_no_ceil

    ; hit solid ceiling
    push cx
    xor  ax, ax
    mov  al, bh
    inc  al
    mov  bx, TILE_SZ
    mul  bx
    pop  cx
    add  ax, cx
    mov  [my], ax
    cmp  word [mvy], 0
    jge  .mt_blk_trig
    mov  word [mvy], GRAVITY
.mt_blk_trig:
    call tile_at
    call mt_hit_block
.mt_no_ceil:

    ; LEFT WALL
    mov  ax, [my]
    sub  ax, 8
    xor  dx, dx
    mov  bx, TILE_SZ
    div  bx
    mov  bh, al             ; mid-body row

    mov  ax, [mx]
    add  ax, 2
    xor  dx, dx
    div  bx
    mov  bl, al
    call tile_at
    call is_solid
    jz   .mt_no_lwall
    xor  ax, ax
    mov  al, bl
    inc  al
    mov  bx, TILE_SZ
    mul  bx
    sub  ax, 2
    mov  [mx], ax
    cmp  word [mvx], 0
    jge  .mt_no_lwall
    mov  word [mvx], 0
.mt_no_lwall:

    ; RIGHT WALL
    mov  ax, [my]
    sub  ax, 8
    xor  dx, dx
    mov  bx, TILE_SZ
    div  bx
    mov  bh, al

    mov  ax, [mx]
    add  ax, 13
    xor  dx, dx
    div  bx
    mov  bl, al
    call tile_at
    call is_solid
    jz   .mt_no_rwall
    xor  ax, ax
    mov  al, bl
    mov  bx, TILE_SZ
    mul  bx
    sub  ax, 14
    mov  [mx], ax
    cmp  word [mvx], 0
    jle  .mt_no_rwall
    mov  word [mvx], 0
.mt_no_rwall:
    ret

; -----------------------------------------------------------------------------
; mt_hit_block — handle hitting block from below
; -----------------------------------------------------------------------------
mt_hit_block:
    cmp  al, TILE_QCOIN
    jne  .mhb_qmush
    mov  al, TILE_EMPTY
    call set_tile
    inc  word [coins]
    mov  ax, 200
    call add_score
    ret
.mhb_qmush:
    cmp  al, TILE_QMUSH
    jne  .mhb_brick
    mov  al, TILE_EMPTY
    call set_tile
    xor  ax, ax
    mov  al, bl
    mov  bx, TILE_SZ
    mul  bx
    mov  [mush_x], ax
    xor  ax, ax
    mov  al, bh
    mov  bx, TILE_SZ
    mul  bx
    mov  [mush_y], ax
    mov  word [mush_vx], MUSH_SPD
    mov  word [mush_vy], 0
    mov  byte [mush_on], 1
    ret
.mhb_brick:
    cmp  al, TILE_BRICK
    jne  .mhb_done
    cmp  byte [mform], MS_SUPER
    jne  .mhb_done
    mov  al, TILE_SKY
    call set_tile
    mov  ax, 50
    call add_score
.mhb_done:
    ret

; -----------------------------------------------------------------------------
; ue_one_entity — update one enemy entity at SI
; -----------------------------------------------------------------------------
ue_one_entity:
    cmp  byte [si+12], 0
    jnz  .uoe_chk_dead
    ret
.uoe_chk_dead:
    cmp  byte [si+1], ES_DEAD
    jne  .uoe_chk_flat
    ret
.uoe_chk_flat:
    ; flat Goomba countdown
    cmp  byte [si+1], ES_FLAT
    jne  .uoe_active
    cmp  byte [si+11], 0
    je   .uoe_kill_flat
    dec  byte [si+11]
    ret
.uoe_kill_flat:
    mov  byte [si+1], ES_DEAD
    mov  byte [si+12], 0
    ret

.uoe_active:
    ; decrement grace timer if shell
    cmp  byte [si+11], 0
    je   .uoe_no_tmr
    dec  byte [si+11]
.uoe_no_tmr:

    ; apply gravity
    mov  ax, [si+8]
    add  ax, GRAVITY
    cmp  ax, MAX_FALL
    jle  .uoe_vyok
    mov  ax, MAX_FALL
.uoe_vyok:
    mov  [si+8], ax

    ; apply horizontal speed
    mov  ax, [si+6]
    sar  ax, VEL_SHIFT
    add  [si+2], ax

    ; apply vertical speed
    mov  ax, [si+8]
    sar  ax, VEL_SHIFT
    add  [si+4], ax

    ; floor check
    mov  ax, [si+4]         ; feet Y
    xor  dx, dx
    mov  bx, TILE_SZ
    div  bx
    mov  bh, al
    mov  ax, [si+2]
    add  ax, 8
    xor  dx, dx
    div  bx
    mov  bl, al
    call tile_at
    call is_solid
    jz   .uoe_no_floor
    cmp  word [si+8], 0
    jl   .uoe_no_floor
    xor  ax, ax
    mov  al, bh
    mov  bx, TILE_SZ
    mul  bx
    mov  [si+4], ax
    mov  word [si+8], 0
.uoe_no_floor:

    ; pit death
    cmp  word [si+4], SCREEN_H + 32
    jle  .uoe_no_pit
    mov  byte [si+1], ES_DEAD
    mov  byte [si+12], 0
    ret
.uoe_no_pit:

    ; world-bound turns
    cmp  word [si+2], 0
    jge  .uoe_no_lw
    mov  word [si+2], 0
    neg  word [si+6]
    xor  byte [si+10], 1
.uoe_no_lw:
    cmp  word [si+2], LVL_W - 16
    jle  .uoe_no_rw
    mov  word [si+2], LVL_W - 16
    neg  word [si+6]
    xor  byte [si+10], 1
.uoe_no_rw:

    ; OBSTACLE / WALL TURNS
    mov  ax, [si+4]
    sub  ax, 8              ; mid-body row
    xor  dx, dx
    mov  bx, TILE_SZ
    div  bx
    mov  bh, al

    cmp  word [si+6], 0
    jge  .uoe_chk_rwall

    ; Moving LEFT: check left edge
    mov  ax, [si+2]
    add  ax, 1
    xor  dx, dx
    div  bx
    mov  bl, al
    call tile_at
    call is_solid
    jz   .uoe_chk_koopa_ledge
    ; hit left wall: turn right and snap out
    neg  word [si+6]
    mov  byte [si+10], 0
    xor  ax, ax
    mov  al, bl
    inc  al
    mov  bx, TILE_SZ
    mul  bx
    mov  [si+2], ax
    ret

.uoe_chk_rwall:
    ; Moving RIGHT: check right edge
    mov  ax, [si+2]
    add  ax, 15
    xor  dx, dx
    div  bx
    mov  bl, al
    call tile_at
    call is_solid
    jz   .uoe_chk_koopa_ledge
    ; hit right wall: turn left and snap out
    neg  word [si+6]
    mov  byte [si+10], 1
    xor  ax, ax
    mov  al, bl
    mov  bx, TILE_SZ
    mul  bx
    sub  ax, 16
    mov  [si+2], ax
    ret

.uoe_chk_koopa_ledge:
    ; Koopa Troopa turns around at platform edges (Section 5.5)
    cmp  byte [si+0], ET_KOOPA
    jne  .uoe_done
    cmp  byte [si+1], ES_ALIVE
    jne  .uoe_done
    ; check tile below leading foot
    mov  ax, [si+4]
    add  ax, 2              ; below feet
    xor  dx, dx
    mov  bx, TILE_SZ
    div  bx
    mov  bh, al             ; row below feet
    cmp  word [si+6], 0
    jge  .uoe_k_rledge
    ; left foot ledge check
    mov  ax, [si+2]
    sub  ax, 2
    xor  dx, dx
    div  bx
    mov  bl, al
    call tile_at
    call is_solid
    jnz  .uoe_done
    ; ledge ahead: turn right!
    neg  word [si+6]
    mov  byte [si+10], 0
    ret
.uoe_k_rledge:
    ; right foot ledge check
    mov  ax, [si+2]
    add  ax, 18
    xor  dx, dx
    div  bx
    mov  bl, al
    call tile_at
    call is_solid
    jnz  .uoe_done
    ; ledge ahead: turn left!
    neg  word [si+6]
    mov  byte [si+10], 1
.uoe_done:
    ret

; -----------------------------------------------------------------------------
; ue_shell_vs_enemies — sliding shell defeats other enemies (+500 pts)
; -----------------------------------------------------------------------------
ue_shell_vs_enemies:
    push si
    push di
    push cx
    lea  si, [enttbl]
    mov  cx, MAX_ENT
.usve_outer:
    cmp  byte [si+12], 0
    jz   .usve_next_out
    cmp  byte [si+1], ES_SLIDE
    jne  .usve_next_out

    ; SI is sliding shell. Check against DI
    push cx
    lea  di, [enttbl]
    mov  cx, MAX_ENT
.usve_inner:
    cmp  si, di
    je   .usve_next_in
    cmp  byte [di+12], 0
    jz   .usve_next_in
    cmp  byte [di+1], ES_ALIVE
    jne  .usve_next_in

    ; check AABB between SI (shell) and DI (enemy)
    mov  ax, [si+2]
    sub  ax, [di+2]
    cmp  ax, 14
    jge  .usve_next_in
    cmp  ax, -14
    jle  .usve_next_in
    mov  ax, [si+4]
    sub  ax, [di+4]
    cmp  ax, 14
    jge  .usve_next_in
    cmp  ax, -14
    jle  .usve_next_in

    ; Shell hits enemy: destroy enemy and add 500 points!
    mov  byte [di+1], ES_DEAD
    mov  byte [di+12], 0
    mov  ax, 500
    call add_score

.usve_next_in:
    add  di, ENT_SZ
    dec  cx
    jnz  .usve_inner
    pop  cx

.usve_next_out:
    add  si, ENT_SZ
    dec  cx
    jnz  .usve_outer
    pop  cx
    pop  di
    pop  si
    ret

; -----------------------------------------------------------------------------
; update_enemies — update all active enemies
; -----------------------------------------------------------------------------
update_enemies:
    push si
    push cx
    lea  si, [enttbl]
    mov  cx, MAX_ENT
.ue_loop:
    push cx
    call ue_one_entity
    add  si, ENT_SZ
    pop  cx
    dec  cx
    jnz  .ue_loop
    pop  cx
    pop  si
    call ue_shell_vs_enemies
    ret

; -----------------------------------------------------------------------------
; update_mushroom — move mushroom and check collection by Mario
; -----------------------------------------------------------------------------
update_mushroom:
    cmp  byte [mush_on], 0
    jnz  .um_go
    ret
.um_go:
    ; gravity
    mov  ax, [mush_vy]
    add  ax, GRAVITY
    cmp  ax, MAX_FALL
    jle  .um_mvy_ok
    mov  ax, MAX_FALL
.um_mvy_ok:
    mov  [mush_vy], ax

    ; move X and Y
    mov  ax, [mush_vx]
    sar  ax, VEL_SHIFT
    add  [mush_x], ax
    mov  ax, [mush_vy]
    sar  ax, VEL_SHIFT
    add  [mush_y], ax

    ; floor
    mov  ax, [mush_y]
    xor  dx, dx
    mov  bx, TILE_SZ
    div  bx
    mov  bh, al
    mov  ax, [mush_x]
    add  ax, 8
    xor  dx, dx
    div  bx
    mov  bl, al
    call tile_at
    call is_solid
    jz   .um_mfloor_ok
    cmp  word [mush_vy], 0
    jl   .um_mfloor_ok
    xor  ax, ax
    mov  al, bh
    mov  bx, TILE_SZ
    mul  bx
    mov  [mush_y], ax
    mov  word [mush_vy], 0
.um_mfloor_ok:

    ; bounds
    cmp  word [mush_x], 0
    jge  .um_mlw_ok
    mov  word [mush_x], 0
    neg  word [mush_vx]
.um_mlw_ok:
    cmp  word [mush_x], LVL_W - 16
    jle  .um_mrw_ok
    mov  word [mush_x], LVL_W - 16
    neg  word [mush_vx]
.um_mrw_ok:

    ; wall turns
    mov  ax, [mush_y]
    sub  ax, 8
    xor  dx, dx
    mov  bx, TILE_SZ
    div  bx
    mov  bh, al
    mov  ax, [mush_x]
    add  ax, 2
    xor  dx, dx
    div  bx
    mov  bl, al
    call tile_at
    call is_solid
    jz   .um_mrwall_chk
    neg  word [mush_vx]
    jmp  .um_mario_touch
.um_mrwall_chk:
    mov  ax, [mush_x]
    add  ax, 13
    xor  dx, dx
    div  bx
    mov  bl, al
    call tile_at
    call is_solid
    jz   .um_mario_touch
    neg  word [mush_vx]

.um_mario_touch:
    ; AABB vs Mario
    mov  ax, [mush_x]
    sub  ax, [mx]
    cmp  ax, 16
    jge  .um_done
    cmp  ax, -16
    jle  .um_done
    mov  ax, [mush_y]
    sub  ax, [my]
    cmp  ax, 16
    jge  .um_done
    cmp  ax, -16
    jle  .um_done

    ; Mario collected mushroom!
    mov  byte [mush_on], 0
    cmp  byte [mform], MS_SUPER
    je   .um_already_super
    mov  byte [mform], MS_SUPER
    mov  ax, 1000
    call add_score
    ret
.um_already_super:
    mov  ax, 1000
    call add_score
.um_done:
    ret

; -----------------------------------------------------------------------------
; rc_do_stomp — resolve stomp on entity at SI
; -----------------------------------------------------------------------------
rc_do_stomp:
    cmp  byte [si+1], ES_SLIDE
    jne  .rcs_not_slide
    ; stop sliding shell
    mov  byte [si+1], ES_STILL
    mov  word [si+6], 0
    jmp  .rcs_score

.rcs_not_slide:
    cmp  byte [si+0], ET_GOOMBA
    jne  .rcs_koopa
    ; flatten Goomba
    mov  byte [si+1], ES_FLAT
    mov  byte [si+11], 30   ; about 1 second
    mov  word [si+6], 0
    jmp  .rcs_score

.rcs_koopa:
    ; Koopa turns into shell
    mov  byte [si+1], ES_STILL
    mov  word [si+6], 0

.rcs_score:
    ; award stomp chain score
    xor  bx, bx
    mov  bl, [schainx]
    cmp  bx, 10
    jge  .rcs_chain_cap
    shl  bx, 1
    mov  ax, [stomp_scores+bx]
    test ax, ax
    jnz  .rcs_pts
    inc  byte [mlives]
    jmp  .rcs_bounce
.rcs_pts:
    call add_score
    jmp  .rcs_bounce
.rcs_chain_cap:
    mov  ax, 1000
    call add_score

.rcs_bounce:
    inc  byte [schainx]
    mov  word [mvy], STOMP_BNC
    ; higher bounce if jump key held
    mov  al, SC_SPACE
    call key_held
    jz   .rcs_no_hbnc
    mov  word [mvy], JUMP_VEL
.rcs_no_hbnc:
    mov  byte [mon_gnd], 0
    mov  byte [mjump], 1
    ret

; -----------------------------------------------------------------------------
; rc_do_hurt — hurt Mario from side hit
; -----------------------------------------------------------------------------
rc_do_hurt:
    cmp  byte [mform], MS_SUPER
    jne  .rch_die
    ; Super Mario demotes to Small Mario with 2s invulnerability
    mov  byte [mform], MS_SMALL
    mov  word [minvuln], 90 ; about 1.5 - 2 seconds
    ret
.rch_die:
    ; Small Mario dies
    mov  word [gstate], GS_DYING
    mov  word [mdtimer], 90
    ret

; -----------------------------------------------------------------------------
; rc_do_kick — kick stationary shell at SI
; -----------------------------------------------------------------------------
rc_do_kick:
    mov  byte [si+1], ES_SLIDE
    mov  byte [si+11], 8    ; 8 frames grace time
    mov  ax, [mx]
    cmp  ax, [si+2]
    jle  .rck_right
    mov  word [si+6], -SHELL_SPD
    jmp  .rck_score
.rck_right:
    mov  word [si+6], SHELL_SPD
.rck_score:
    mov  ax, 400
    call add_score
    ret

; -----------------------------------------------------------------------------
; rc_one_entity — test and resolve collision between Mario and entity at SI
; -----------------------------------------------------------------------------
rc_one_entity:
    cmp  byte [si+12], 0
    jz   .rco_skip
    cmp  byte [si+1], ES_DEAD
    jz   .rco_skip
    cmp  byte [si+1], ES_FLAT
    jz   .rco_skip

    ; HORIZONTAL OVERLAP: |mx - ex| < 12
    mov  ax, [mx]
    sub  ax, [si+2]
    cmp  ax, 12
    jge  .rco_skip
    cmp  ax, -12
    jle  .rco_skip

    ; VERTICAL OVERLAP:
    ; Mario top = my - mheight, Mario feet = my
    ; Enemy top = ey - 16, Enemy feet = ey
    mov  cx, 16
    cmp  byte [mform], MS_SUPER
    jne  .rco_sh
    mov  cx, 32
.rco_sh:
    ; check (my - height) < ey
    mov  ax, [my]
    sub  ax, cx
    cmp  ax, [si+4]
    jge  .rco_skip
    ; check my > (ey - 16)
    mov  ax, [si+4]
    sub  ax, 16
    cmp  [my], ax
    jle  .rco_skip

    ; OVERLAP DETECTED!
    ; Check Stomp vs Side-hit:
    ; Stomp requires:
    ; 1) Mario falling: mvy >= 0
    ; 2) Mario feet near enemy top: my <= ey - 4
    cmp  word [mvy], 0
    jl   .rco_side_contact
    mov  ax, [si+4]
    sub  ax, 4
    cmp  [my], ax
    jg   .rco_side_contact

    ; STOMP!
    call rc_do_stomp
    ret

.rco_side_contact:
    ; If stationary shell: touching it kicks it!
    cmp  byte [si+1], ES_STILL
    je   .rco_do_kick

    ; If sliding shell within grace period: ignore!
    cmp  byte [si+1], ES_SLIDE
    jne  .rco_chk_invuln
    cmp  byte [si+11], 0
    ja   .rco_skip

.rco_chk_invuln:
    ; If Mario is currently invulnerable: ignore!
    cmp  word [minvuln], 0
    ja   .rco_skip

    ; Normal side hit: hurts Mario!
    call rc_do_hurt
    ret

.rco_do_kick:
    call rc_do_kick
.rco_skip:
    ret

; -----------------------------------------------------------------------------
; resolve_collisions — check Mario vs all entities
; -----------------------------------------------------------------------------
resolve_collisions:
    push si
    push cx
    lea  si, [enttbl]
    mov  cx, MAX_ENT
.rc_loop:
    push cx
    call rc_one_entity
    add  si, ENT_SZ
    pop  cx
    dec  cx
    jnz  .rc_loop
    pop  cx
    pop  si
    ret

; -----------------------------------------------------------------------------
; update_camera — scroll camera right as Mario passes screen center
; Never scroll back left (Section 5.3)
; -----------------------------------------------------------------------------
update_camera:
    mov  ax, [mx]
    sub  ax, 160            ; new_camera
    cmp  ax, [cam_x]
    jle  .uc_done           ; never decrease camera
    cmp  ax, LVL_W - SCREEN_W
    jle  .uc_set
    mov  ax, LVL_W - SCREEN_W
.uc_set:
    mov  [cam_x], ax
.uc_done:
    ret

; -----------------------------------------------------------------------------
; update_clock — count down 1 unit per real second
; -----------------------------------------------------------------------------
update_clock:
    inc  word [sec_acc]
    cmp  word [sec_acc], 60 ; 60 frames ≈ 1 second
    jl   .uclk_done
    mov  word [sec_acc], 0
    cmp  word [timeleft], 0
    je   .uclk_time_out
    dec  word [timeleft]
    ret
.uclk_time_out:
    mov  word [gstate], GS_DYING
    mov  word [mdtimer], 90
.uclk_done:
    ret

; -----------------------------------------------------------------------------
; update_invuln — decrement invulnerability timer
; -----------------------------------------------------------------------------
update_invuln:
    cmp  word [minvuln], 0
    je   .uinv_done
    dec  word [minvuln]
.uinv_done:
    ret

; -----------------------------------------------------------------------------
; check_pit_death — Mario dies if falling into pit (Section 5.8)
; -----------------------------------------------------------------------------
check_pit_death:
    cmp  word [my], SCREEN_H + 20
    jl   .cpd_done
    cmp  word [gstate], GS_PLAY
    jne  .cpd_done
    mov  word [gstate], GS_DYING
    mov  word [mdtimer], 60
.cpd_done:
    ret

; =============================================================================
; RENDERING PROCEDURES
; =============================================================================

; -----------------------------------------------------------------------------
; dt_pick_colour — assign tile colour for AL
; Returns CF=0 to draw, CF=1 to skip
; -----------------------------------------------------------------------------
dt_pick_colour:
    cmp  al, TILE_SKY
    je   .dtpc_skip
    cmp  al, TILE_GND
    jne  .dtpc_ngnd
    mov  byte [rcol], COL_BROWN
    clc
    ret
.dtpc_ngnd:
    cmp  al, TILE_BRICK
    jne  .dtpc_nbrk
    mov  byte [rcol], COL_RED
    clc
    ret
.dtpc_nbrk:
    cmp  al, TILE_QCOIN
    jne  .dtpc_nqc
    mov  byte [rcol], COL_YELLOW
    clc
    ret
.dtpc_nqc:
    cmp  al, TILE_QMUSH
    jne  .dtpc_nqm
    mov  byte [rcol], COL_YELLOW
    clc
    ret
.dtpc_nqm:
    cmp  al, TILE_EMPTY
    jne  .dtpc_nemp
    mov  byte [rcol], COL_GRAY
    clc
    ret
.dtpc_nemp:
    cmp  al, TILE_PIPE
    jne  .dtpc_npipe
    mov  byte [rcol], COL_GREEN
    clc
    ret
.dtpc_npipe:
    cmp  al, TILE_STAIR
    jne  .dtpc_nstair
    mov  byte [rcol], COL_GRAY
    clc
    ret
.dtpc_nstair:
    cmp  al, TILE_FLAG
    jne  .dtpc_nflag
    mov  byte [rcol], COL_WHITE
    clc
    ret
.dtpc_nflag:
    cmp  al, TILE_COIN
    je   .dtpc_skip         ; coin rendered separately
    mov  byte [rcol], COL_GRAY
    clc
    ret
.dtpc_skip:
    stc
    ret

; -----------------------------------------------------------------------------
; draw_one_tile — render single tile at (AX=sx, CX=sy), BL=col, BH=row
; -----------------------------------------------------------------------------
draw_one_tile:
    push bx
    call tile_at
    cmp  al, TILE_SKY
    je   .dot_done
    cmp  al, TILE_COIN
    jne  .dot_regular
    ; Coin: 8x8 yellow square centred
    pop  bx
    push bx
    push si
    mov  byte [rcol], COL_YELLOW
    add  ax, 4
    add  cx, 4
    mov  bx, cx
    mov  cx, 8
    mov  dx, 8
    call fill_rect
    pop  si
    pop  bx
    ret
.dot_regular:
    call dt_pick_colour
    jc   .dot_done
    pop  bx
    push bx
    push si
    mov  bx, cx
    mov  cx, TILE_SZ
    mov  dx, TILE_SZ
    call fill_rect
    pop  si
    pop  bx
    ret
.dot_done:
    pop  bx
    ret

; -----------------------------------------------------------------------------
; draw_tilemap — render visible tiles using cam_x
; -----------------------------------------------------------------------------
draw_tilemap:
    mov  ax, [cam_x]
    xor  dx, dx
    mov  bx, TILE_SZ
    div  bx
    mov  [dtm_scol], al
    mov  [dtm_xoff], dx

    xor  bh, bh             ; BH = row 0..MAP_ROWS-1
.dtm_row:
    cmp  bh, MAP_ROWS
    jl   .dtm_row_ok
    ret
.dtm_row_ok:
    mov  al, [dtm_scol]
    mov  bl, al             ; BL = col
.dtm_col:
    xor  ax, ax
    mov  al, bl
    sub  al, [dtm_scol]
    shl  ax, 4
    sub  ax, [dtm_xoff]
    cmp  ax, SCREEN_W
    jl   .dtm_col_ok
    jmp  .dtm_col_done
.dtm_col_ok:
    xor  cx, cx
    mov  cl, bh
    shl  cx, 4              ; CX = screen_y
    push bx
    call draw_one_tile
    pop  bx
    inc  bl
    cmp  bl, MAP_COLS
    jl   .dtm_col
.dtm_col_done:
    inc  bh
    jmp  .dtm_row

; -----------------------------------------------------------------------------
; draw_mario — render Mario sprite
; -----------------------------------------------------------------------------
draw_mario:
    push bp
    push di
    push si
    push cx

    mov  ax, [mx]
    sub  ax, [cam_x]
    cmp  ax, -16
    jl   .dm_skip
    cmp  ax, SCREEN_W
    jl   .dm_in_bounds
.dm_skip:
    pop  cx
    pop  si
    pop  di
    pop  bp
    ret
.dm_in_bounds:
    mov  bp, ax             ; BP = screen_x

    mov  cx, 16
    cmp  byte [mform], MS_SUPER
    jne  .dm_sh
    mov  cx, 32
.dm_sh:
    mov  di, [my]
    sub  di, cx             ; DI = top of sprite

    ; Invulnerability blinking (every 4 ticks)
    cmp  word [minvuln], 0
    je   .dm_draw
    mov  ax, [tickcnt]
    and  ax, 4
    jnz  .dm_draw
    jmp  .dm_done

.dm_draw:
    ; Hat (brown)
    mov  byte [rcol], COL_BROWN
    mov  ax, bp
    mov  bx, di
    mov  cx, 16
    mov  dx, 4
    call fill_rect

    ; Body (red)
    mov  byte [rcol], COL_RED
    mov  ax, bp
    mov  bx, di
    add  bx, 4
    mov  cx, 16
    mov  dx, 8
    cmp  byte [mform], MS_SUPER
    jne  .dm_bsmall
    mov  dx, 18
.dm_bsmall:
    call fill_rect

    ; Face (skin)
    mov  byte [rcol], COL_SKIN
    mov  ax, bp
    add  ax, 2
    mov  bx, di
    add  bx, 4
    mov  cx, 12
    mov  dx, 6
    call fill_rect

    ; Left leg (blue)
    mov  byte [rcol], COL_LTBLUE
    mov  ax, bp
    mov  bx, [my]
    sub  bx, 6
    mov  cx, 5
    mov  dx, 6
    call fill_rect

    ; Right leg (blue)
    mov  ax, bp
    add  ax, 9
    mov  bx, [my]
    sub  bx, 6
    mov  cx, 5
    mov  dx, 6
    call fill_rect

.dm_done:
    pop  cx
    pop  si
    pop  di
    pop  bp
    ret

; -----------------------------------------------------------------------------
; de_draw_goomba — render Goomba at BP=sx, DI=sy
; -----------------------------------------------------------------------------
de_draw_goomba:
    mov  byte [rcol], COL_BROWN
    mov  ax, bp
    add  ax, 1
    mov  bx, di
    mov  cx, 14
    mov  dx, 14
    call fill_rect
    mov  byte [rcol], COL_BLACK
    mov  ax, bp
    add  ax, 2
    mov  bx, di
    add  bx, 11
    mov  cx, 4
    mov  dx, 4
    call fill_rect
    mov  ax, bp
    add  ax, 10
    mov  bx, di
    add  bx, 11
    mov  cx, 4
    mov  dx, 4
    call fill_rect
    ret

; -----------------------------------------------------------------------------
; de_draw_koopa — render Koopa Troopa at BP=sx, DI=sy
; -----------------------------------------------------------------------------
de_draw_koopa:
    mov  byte [rcol], COL_GREEN
    mov  ax, bp
    add  ax, 2
    mov  bx, di
    mov  cx, 12
    mov  dx, 14
    call fill_rect
    mov  byte [rcol], COL_YELLOW
    mov  ax, bp
    add  ax, 3
    mov  bx, di
    add  bx, 2
    mov  cx, 10
    mov  dx, 10
    call fill_rect
    ret

; -----------------------------------------------------------------------------
; de_draw_shell — render Shell at BP=sx, DI=sy
; -----------------------------------------------------------------------------
de_draw_shell:
    mov  byte [rcol], COL_GREEN
    mov  ax, bp
    add  ax, 1
    mov  bx, di
    add  bx, 6
    mov  cx, 14
    mov  dx, 10
    call fill_rect
    mov  byte [rcol], COL_YELLOW
    mov  ax, bp
    add  ax, 3
    mov  bx, di
    add  bx, 8
    mov  cx, 10
    mov  dx, 6
    call fill_rect
    ret

; -----------------------------------------------------------------------------
; de_draw_flat — render squished Goomba at BP=sx, DI=sy
; -----------------------------------------------------------------------------
de_draw_flat:
    mov  byte [rcol], COL_BROWN
    mov  ax, bp
    add  ax, 1
    mov  bx, di
    add  bx, 13
    mov  cx, 14
    mov  dx, 3
    call fill_rect
    ret

; -----------------------------------------------------------------------------
; de_one_enemy — render one enemy at SI
; -----------------------------------------------------------------------------
de_one_enemy:
    cmp  byte [si+12], 0
    jz   .doe_done
    cmp  byte [si+1], ES_DEAD
    jz   .doe_done

    mov  ax, [si+2]
    sub  ax, [cam_x]
    cmp  ax, -16
    jl   .doe_done
    cmp  ax, SCREEN_W
    jge  .doe_done
    mov  bp, ax
    mov  di, [si+4]
    sub  di, 16

    cmp  byte [si+1], ES_FLAT
    jne  .doe_not_flat
    call de_draw_flat
    ret
.doe_not_flat:
    cmp  byte [si+1], ES_STILL
    je   .doe_is_shell
    cmp  byte [si+1], ES_SLIDE
    jne  .doe_not_shell
.doe_is_shell:
    call de_draw_shell
    ret
.doe_not_shell:
    cmp  byte [si+0], ET_GOOMBA
    jne  .doe_koopa
    call de_draw_goomba
    ret
.doe_koopa:
    call de_draw_koopa
.doe_done:
    ret

; -----------------------------------------------------------------------------
; draw_enemies — render all active enemies
; -----------------------------------------------------------------------------
draw_enemies:
    push si
    push cx
    push bp
    push di
    lea  si, [enttbl]
    mov  cx, MAX_ENT
.de_loop:
    push cx
    call de_one_enemy
    add  si, ENT_SZ
    pop  cx
    dec  cx
    jnz  .de_loop
    pop  di
    pop  bp
    pop  cx
    pop  si
    ret

; -----------------------------------------------------------------------------
; draw_mushroom — render power-up mushroom
; -----------------------------------------------------------------------------
draw_mushroom:
    cmp  byte [mush_on], 0
    jnz  .dmush_go
    ret
.dmush_go:
    push bp
    push di
    push si
    push cx
    mov  ax, [mush_x]
    sub  ax, [cam_x]
    cmp  ax, -16
    jl   .dmush_skip
    cmp  ax, SCREEN_W
    jl   .dmush_in_bounds
.dmush_skip:
    pop  cx
    pop  si
    pop  di
    pop  bp
    ret
.dmush_in_bounds:
    mov  bp, ax
    mov  di, [mush_y]
    sub  di, 16

    ; red cap
    mov  byte [rcol], COL_RED
    mov  ax, bp
    mov  bx, di
    mov  cx, 16
    mov  dx, 10
    call fill_rect
    ; white spots
    mov  byte [rcol], COL_WHITE
    mov  ax, bp
    add  ax, 3
    mov  bx, di
    add  bx, 2
    mov  cx, 3
    mov  dx, 3
    call fill_rect
    mov  ax, bp
    add  ax, 10
    mov  bx, di
    add  bx, 2
    mov  cx, 3
    mov  dx, 3
    call fill_rect
    ; skin stem
    mov  byte [rcol], COL_SKIN
    mov  ax, bp
    add  ax, 3
    mov  bx, di
    add  bx, 10
    mov  cx, 10
    mov  dx, 6
    call fill_rect
.dmush_done:
    pop  cx
    pop  si
    pop  di
    pop  bp
    ret

; -----------------------------------------------------------------------------
; draw_hud — render HUD bar (Score, Coins, World, Time, Lives, HP hearts)
; -----------------------------------------------------------------------------
draw_hud:
    ; top black bar
    mov  byte [rcol], COL_BLACK
    xor  ax, ax
    xor  bx, bx
    mov  cx, SCREEN_W
    mov  dx, HUD_H
    call fill_rect

    mov  byte [rcol], COL_WHITE

    ; SCORE
    lea  si, [s_score]
    mov  bx, 2
    mov  dx, 1
    call draw_str
    mov  ax, [score_lo]
    mov  bx, 2
    mov  dx, 9
    call draw_dec

    ; COIN count
    lea  si, [s_coin]
    mov  bx, 60
    mov  dx, 1
    call draw_str
    mov  ax, [coins]
    mov  bx, 60
    mov  dx, 9
    call draw_dec

    ; WORLD 1-1
    lea  si, [s_world]
    mov  bx, 120
    mov  dx, 1
    call draw_str

    ; LIVES: "M X <lives>"
    lea  si, [s_m]
    mov  bx, 195
    mov  dx, 1
    call draw_str
    lea  si, [s_x]
    mov  bx, 205
    mov  dx, 1
    call draw_str
    xor  ax, ax
    mov  al, [mlives]
    mov  bx, 215
    mov  dx, 1
    call draw_str

    ; HP HEARTS (Section 5.14)
    lea  si, [s_hp]
    mov  bx, 195
    mov  dx, 9
    call draw_str
    ; Heart 1 (always filled)
    mov  byte [rcol], COL_RED
    mov  ax, 215
    mov  bx, 10
    mov  cx, 5
    mov  dx, 5
    call fill_rect
    ; Heart 2 (filled only if Super Mario, HP=2)
    cmp  byte [mform], MS_SUPER
    jne  .hud_h2_empty
    mov  byte [rcol], COL_RED
    jmp  .hud_h2_draw
.hud_h2_empty:
    mov  byte [rcol], COL_GRAY
.hud_h2_draw:
    mov  ax, 223
    mov  bx, 10
    mov  cx, 5
    mov  dx, 5
    call fill_rect

    ; TIME
    mov  byte [rcol], COL_WHITE
    lea  si, [s_time]
    mov  bx, 270
    mov  dx, 1
    call draw_str
    mov  ax, [timeleft]
    mov  bx, 270
    mov  dx, 9
    call draw_dec
    ret

; =============================================================================
; GAME STATE HANDLERS
; =============================================================================

; -----------------------------------------------------------------------------
; st_title — title screen handler
; -----------------------------------------------------------------------------
st_title:
    call clear_fb

    mov  byte [rcol], COL_WHITE
    lea  si, [s_title1]
    mov  dx, 50
    call draw_centred

    mov  byte [rcol], COL_YELLOW
    lea  si, [s_title2]
    mov  dx, 80
    call draw_centred

    mov  byte [rcol], COL_GREEN
    lea  si, [s_press]
    mov  dx, 120
    call draw_centred

    mov  byte [rcol], COL_GRAY
    lea  si, [s_esc]
    mov  dx, 150
    call draw_centred

    call flip_fb

    mov  al, SC_ENTER
    call key_held
    jz   .stt_chk_esc
    mov  word [score_lo], 0
    mov  word [score_hi], 0
    mov  byte [mlives], 3
    call init_level
    mov  word [gstate], GS_PLAY
    ret

.stt_chk_esc:
    mov  al, SC_ESC
    call key_held
    jz   .stt_done
    mov  word [gstate], GS_EXIT
.stt_done:
    ret

; -----------------------------------------------------------------------------
; st_play — gameplay frame handler
; -----------------------------------------------------------------------------
st_play:
    call update_mario
    call mario_tcol
    call update_enemies
    call update_mushroom
    call resolve_collisions
    call check_pit_death
    call update_clock
    call update_invuln
    call update_camera

    call clear_fb
    call draw_tilemap
    call draw_enemies
    call draw_mushroom
    call draw_mario
    call draw_hud
    call flip_fb

    ; P key: pause
    mov  al, SC_P
    call key_held
    jz   .stp_chk_esc
    mov  word [gstate], GS_PAUSE
.stp_chk_esc:
    mov  al, SC_ESC
    call key_held
    jz   .stp_done
    mov  word [gstate], GS_TITLE
.stp_done:
    ret

; -----------------------------------------------------------------------------
; st_pause — pause screen handler
; -----------------------------------------------------------------------------
st_pause:
    call clear_fb
    call draw_tilemap
    call draw_enemies
    call draw_mario
    call draw_hud

    mov  byte [rcol], COL_WHITE
    lea  si, [s_paused]
    mov  dx, 100
    call draw_centred
    call flip_fb

    mov  al, SC_P
    call key_held
    jz   .stpa_chk_esc
    mov  word [gstate], GS_PLAY
.stpa_chk_esc:
    mov  al, SC_ESC
    call key_held
    jz   .stpa_done
    mov  word [gstate], GS_TITLE
.stpa_done:
    ret

; -----------------------------------------------------------------------------
; st_dying — death animation (hop and fall), decrease life, restart or Game Over
; -----------------------------------------------------------------------------
st_dying:
    dec  word [mdtimer]
    cmp  word [mdtimer], 0
    jg   .std_anim

    ; death animation finished
    dec  byte [mlives]
    cmp  byte [mlives], 0
    jle  .std_game_over
    call init_level
    mov  word [gstate], GS_PLAY
    ret
.std_game_over:
    mov  word [gstate], GS_OVER
    ret

.std_anim:
    ; death hop: rise first 30 frames then fall
    cmp  word [mdtimer], 60
    jl   .std_fall
    sub  word [my], 4
    jmp  .std_render
.std_fall:
    add  word [my], 4
.std_render:
    call clear_fb
    call draw_tilemap
    call draw_mario
    call draw_hud
    call flip_fb
    ret

; -----------------------------------------------------------------------------
; st_win — flag win sequence & time bonus conversion
; -----------------------------------------------------------------------------
st_win:
    inc  word [wintimer]
    cmp  word [wintimer], 1
    jne  .stw_no_bonus
    ; convert time left to bonus (timeleft * 50)
    mov  ax, [timeleft]
    push dx
    mov  dx, 50
    mul  dx
    pop  dx
    call add_score
.stw_no_bonus:
    call clear_fb
    call draw_tilemap
    call draw_mario
    call draw_hud

    cmp  word [wintimer], 60
    jl   .stw_no_text
    mov  byte [rcol], COL_YELLOW
    lea  si, [s_youwin]
    mov  dx, 90
    call draw_centred
.stw_no_text:
    call flip_fb

    cmp  word [wintimer], 180
    jl   .stw_done
    mov  word [gstate], GS_DONE
.stw_done:
    ret

; -----------------------------------------------------------------------------
; st_done — level complete screen
; -----------------------------------------------------------------------------
st_done:
    call clear_fb
    mov  byte [rcol], COL_WHITE
    lea  si, [s_complete]
    mov  dx, 80
    call draw_centred

    mov  byte [rcol], COL_YELLOW
    mov  ax, [score_lo]
    mov  bx, 130
    mov  dx, 100
    call draw_dec

    mov  byte [rcol], COL_GREEN
    lea  si, [s_press]
    mov  dx, 140
    call draw_centred
    call flip_fb

    mov  al, SC_ENTER
    call key_held
    jz   .std2_done
    mov  word [gstate], GS_TITLE
.std2_done:
    ret

; -----------------------------------------------------------------------------
; st_over — Game Over screen
; -----------------------------------------------------------------------------
st_over:
    call clear_fb
    mov  byte [rcol], COL_RED
    lea  si, [s_gameover]
    mov  dx, 80
    call draw_centred

    mov  byte [rcol], COL_WHITE
    lea  si, [s_press]
    mov  dx, 120
    call draw_centred
    call flip_fb

    mov  al, SC_ENTER
    call key_held
    jz   .sto_chk_esc
    mov  word [score_lo], 0
    mov  word [score_hi], 0
    mov  byte [mlives], 3
    mov  word [gstate], GS_TITLE
    ret
.sto_chk_esc:
    mov  al, SC_ESC
    call key_held
    jz   .sto_done
    mov  word [gstate], GS_EXIT
.sto_done:
    ret

; =============================================================================
; MAIN ENTRY POINT
; =============================================================================
_main:
    cld
    push cs
    pop  ds

    call alloc_fb
    call install_isrs
    call set_vga13
    sti

_loop:
    call wait_retrace

    mov  ax, [gstate]
    cmp  ax, GS_TITLE
    jne  .gs_chk_play
    call st_title
    jmp  _loop
.gs_chk_play:
    cmp  ax, GS_PLAY
    jne  .gs_chk_pause
    call st_play
    jmp  _loop
.gs_chk_pause:
    cmp  ax, GS_PAUSE
    jne  .gs_chk_dying
    call st_pause
    jmp  _loop
.gs_chk_dying:
    cmp  ax, GS_DYING
    jne  .gs_chk_win
    call st_dying
    jmp  _loop
.gs_chk_win:
    cmp  ax, GS_WIN
    jne  .gs_chk_done
    call st_win
    jmp  _loop
.gs_chk_done:
    cmp  ax, GS_DONE
    jne  .gs_chk_over
    call st_done
    jmp  _loop
.gs_chk_over:
    cmp  ax, GS_OVER
    jne  .gs_chk_exit
    call st_over
    jmp  _loop
.gs_chk_exit:
    cmp  ax, GS_EXIT
    jne  _loop

_exit:
    call restore_isrs
    call set_text
    mov  ax, 4C00h
    int  21h

; =============================================================================
; END OF MARIO.ASM
; =============================================================================
