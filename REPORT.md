# PROJECT REPORT: SUPER MARIO BROS ENGINE IN x86 ASSEMBLY

**Course**: EL-2003 Computer Organization & Assembly Language (COAL)  
**Target Architecture**: Intel 8086 / 16-bit x86 Real Mode  
**Development Platform**: DOSBox / MS-DOS  
**Assembler**: Netwide Assembler (NASM)  
**Binary Output**: 16-bit COM Executable (`ORG 100h`)  

---

## 1. Title Page & Student Details

### Project Title
**Design and Implementation of a 16-bit Real Mode Super Mario Bros Engine in x86 Assembly**

### Academic Information
- **Course Code**: EL-2003
- **Course Title**: Computer Organization & Assembly Language
- **Department**: Department of Electrical Engineering / Computer Science
- **Semester**: Fall 2025 / Spring 2026

### Group Members
| Student Name | Roll Number | Section | Contribution Area |
| :--- | :--- | :---: | :--- |
| [Student Name 1] | [25F-XXXX] | BCS-A | Core Physics, Interrupt Hooks (INT 08h, 09h), Collision Engine |
| [Student Name 2] | [25F-XXXX] | BCS-A | Graphics Subsystem, Double Buffering, VGA Mode 13h, Bitmap Font |
| [Student Name 3] | [25F-XXXX] | BCS-A | Enemy AI, Power-Up Entities, State Machine, HUD & Scoring |

---

## 2. Declaration of Authorship

We hereby declare that the project titled **"Super Mario Bros Engine in x86 Assembly"** submitted in partial fulfillment of the requirements for the course **EL-2003 Computer Organization & Assembly Language** is our own original work. No third-party game engines, high-level libraries, or disassembly tools have been utilized. All code has been developed using native x86 Real Mode assembly instructions conforming to the semester project specification.

**Signatures**:  
1. ______________________  
2. ______________________  
3. ______________________  

---

## 3. Executive Summary
This project demonstrates the low-level implementation of a side-scrolling platformer engine on the 16-bit IBM PC architecture. Operating strictly within the Real Mode environment without an operating system graphics framework, the software directly interfaces with PC hardware:
- Intercepts hardware timer (`INT 08h`) and keyboard (`INT 09h`) interrupts through the Interrupt Vector Table (IVT).
- Direct frame buffer management targeting VGA Mode 13h (`320×200`, 256 colors) via segment `0xA000`.
- Flicker-free animation through software double-buffering using conventional DOS memory dynamic allocation (`INT 21h, AH=48h`).
- Integer fixed-step physics engine with sub-pixel scaled velocity units.
- Tilemap rendering, camera scrolling across a 960-pixel world, and multi-entity bounding box collision detection.

---

## 4. System Architecture & Memory Organization

### 4.1 The 16-bit Real Mode Memory Model
In standard `.COM` programs, MS-DOS assigns a single 64 KB segment where all segment registers (`CS`, `DS`, `SS`, `ES`) initially point to the Program Segment Prefix (PSP). Execution begins at offset `0x0100`:
- **Code & Static Data**: Reside in the primary segment (`CS=DS`).
- **Interrupt Vector Table (IVT)**: Located at physical address `0x0000:0x0000` to `0x0000:0x03FF`.
- **BIOS Data Area (BDA)**: Located at `0x0040:0x0000`.
- **VGA Video Memory**: Located at `0xA000:0000` (64,000 bytes mapped directly to video display hardware).
- **Off-Screen Back Buffer**: Dynamically requested from DOS via `INT 21h, AH=48h` (4,000 paragraphs = 64,000 bytes).

```
+-------------------------------------------------------------+ 0x00000
| Interrupt Vector Table (IVT) - 1024 bytes                   |
| - Vector 08h: IRQ0 Timer Vector                             |
| - Vector 09h: IRQ1 Keyboard Vector                          |
+-------------------------------------------------------------+ 0x00400
| BIOS Data Area (BDA)                                        |
+-------------------------------------------------------------+ 0x00500
| Conventional DOS Memory & Free Space                        |
+-------------------------------------------------------------+
| MARIO.COM Single Segment (CS = DS = SS)                     |
| - 0x0100: Entry Point (jmp _main)                           |
| - Level Map (720 bytes)                                     |
| - 8x8 Bitmap Font Table (472 bytes)                         |
| - Game Variables & State Tables                             |
| - Physics, Collision, & Rendering Subroutines               |
+-------------------------------------------------------------+
| Off-Screen Back Buffer Segment (Allocated via INT 21h)      |
| - 64,000 bytes (320x200 linear byte array)                  |
+-------------------------------------------------------------+
| VGA Video Memory Segment (0xA000:0000)                      |
| - Directly drives CRT/display in Mode 13h                   |
+-------------------------------------------------------------+ 0xFFFFF
```

---

## 5. Detailed Module Implementations

### Module 1: VGA Mode 13h Display Initialization
- **BIOS Call**: `INT 10h, AX=0013h` sets 320×200 resolution with 256 indexed colors.
- Linear pixel addressing: Memory offset for coordinate $(X, Y)$ is computed as:
  $$\text{Offset} = Y \times 320 + X$$
- Restoration to standard 80×25 text mode (`AX=0003h`) is performed on exit.

### Module 2: Double Buffering & Frame Blitting
To avoid visual tearing caused by drawing directly to video memory during active raster scan lines:
1. All rendering primitives (`fill_rect`, `draw_char`, `draw_tilemap`) draw into the allocated conventional memory segment (`fb_seg`).
2. At the conclusion of every frame, `flip_fb` performs a bulk transfer:
   ```nasm
   mov ds, [fb_seg]
   mov ax, 0A000h
   mov es, ax
   xor si, si
   xor di, di
   mov cx, 32000    ; 32,000 words = 64,000 bytes
   rep movsw
   ```
3. This 16-bit word copy executes within microseconds in DOSBox, producing smooth 60 FPS output.

### Module 3: Hardware Interrupt Interception
#### Timer Interrupt (INT 08h)
- The BIOS timer fires at ~18.2 Hz (IRQ0).
- Our handler `isr08` increments `tickcnt` and chains execution to the original BIOS handler via `jmp far [cs:old08_off]` to keep system timing consistent.
- The main game loop polls `tickcnt` to regulate frame updates and maintain real-time 1-second game clock decrements.

#### Keyboard Interrupt (INT 09h)
- In real-time gaming, standard BIOS input (`INT 16h`) suffers from key-repeat delay and inability to detect simultaneous key presses.
- Our handler `isr09` intercepts raw scancodes directly from keyboard controller port `60h`:
  - Bit 7 = 0: Key pressed (Make code).
  - Bit 7 = 1: Key released (Break code).
- A 128-byte array (`keytbl`) tracks the live status of every physical key, enabling simultaneous running, jumping, and direction changes.
- Sends End of Interrupt (EOI, `0x20`) to the 8259 Programmable Interrupt Controller (PIC) at port `20h`.

### Module 4: Mario Kinematics & Physics Engine
- **Horizontal Movement**:
  - Left / Right arrows apply acceleration (`WALK_ACCEL = 2`).
  - Terminal walk speed is capped at `MAX_WALK = 24` (1.5 px/frame).
  - Holding Left Shift activates run mode, raising max speed to `MAX_RUN = 36` (2.25 px/frame).
  - When no directional keys are held, ground friction (`FRICTION = 2`) decelerates velocity toward zero.
- **Jump Mechanics & Variable Jump Cutoff**:
  - Jumping initiates with upward velocity `JUMP_VEL = -40`.
  - Releasing Spacebar while rising immediately clamps velocity to `JUMP_CUT = -20`, allowing variable height hops.
  - While airborne, gravity (`GRAVITY = 3`) accelerates downward motion up to `MAX_FALL = 48`.

### Module 5: Tilemap & Collision Resolution
- The world is organized as a 60-column by 12-row matrix of 16×16 tiles.
- Mario’s bounding box (hitbox) is 12 pixels wide and 16 pixels tall (32 pixels for Super Mario).
- **Floor Collision**: Samples left and right foot coordinates. When intersecting solid tiles and moving downward, vertical velocity is zeroed and feet are snapped to tile boundary.
- **Ceiling Collision**: Samples head coordinates. Hitting blocks cancels upward momentum.
- **Wall Collision**: Left and right side probes prevent Mario from penetrating solid vertical surfaces (pipes, stairs).

### Module 6: Interactive World Elements
- **`?`-Blocks**:
  - Coin Variant (`TILE_QCOIN`): Replaces tile with `TILE_EMPTY`, awards 200 points, increments coin counter.
  - Mushroom Variant (`TILE_QMUSH`): Spawns physical Super Mushroom entity sliding out of block.
- **Breakable Bricks (`TILE_BRICK`)**:
  - Small Mario bumps head and bounces down without destroying block.
  - Super Mario shatters the brick (`TILE_SKY`) and receives 50 points.
- **Pits**: Columns 12–13 and 30–32 omit ground tiles. Falling below screen triggers pit death sequence.
- **Flagpole**: Located at column 59. Contact triggers victory state and calculates time bonus score ($T \times 50$).

### Module 7: Power-Up System (Super Mushroom)
- The Super Mushroom is treated as a dynamic entity subject to gravity and horizontal velocity.
- Upon collection:
  - Small Mario transforms to Super Mario (sprite height expands from 16 to 32 pixels).
  - If already Super Mario, collection grants a **1-UP** extra life.
- If Super Mario suffers enemy contact, he does not die; instead, he demotes to Small Mario and receives 90 frames of invulnerability blinking.

### Module 8: Enemy AI & Stomp Combat
- **Goombas**: Patrol back and forth. Wall collisions invert horizontal velocity.
- **Koopa Troopas**: Patrol ground. When stomped, transform into stationary shells (`ES_STILL`).
- **Shell Kicking**: Mario walking into a stationary shell kicks it into high-speed slide mode (`SHELL_SPD = 32`). Sliding shells eliminate other enemies on contact.
- **Stomp Chain**: Consecutive stomps before touching ground trigger exponential scoring:
  $$100 \rightarrow 200 \rightarrow 400 \rightarrow 500 \rightarrow 800 \rightarrow 1000 \rightarrow 2000 \rightarrow 4000 \rightarrow 5000 \rightarrow 8000 \rightarrow \text{1-UP}$$

### Module 9: Heads-Up Display (HUD) & Bitmapped Font
- Embedded 8×8 bitmapped font covering ASCII 32 through 90.
- Top 16-scanline black bar displays live statistics:
  - `SCORE`: 6-digit zero-padded decimal.
  - `LIVES`: Life counter (`X <n>`).
  - `WORLD`: Level identifier (`WORLD 1-1`).
  - `TIME`: Remaining time countdown from 300 seconds.

### Module 10: Finite State Machine (FSM)
The top-level architecture is organized as a clean finite state machine:
- `GS_TITLE` (0): Title screen with banner, controls, waiting for Enter.
- `GS_PLAY` (1): Active gameplay simulation and rendering.
- `GS_PAUSE` (2): Freeze-frame overlay when `P` is pressed.
- `GS_DYING` (3): 120-frame death hop animation before life deduction.
- `GS_WIN` (4): Flagpole descent and time bonus calculation.
- `GS_DONE` (5): Level complete summary screen.
- `GS_OVER` (6): Game Over screen when all lives are depleted.
- `GS_EXIT` (7): Clean shutdown, interrupt unhooking, and DOS return.

---

## 6. Verification and Test Results

| Feature / Rule | Specification Expectation | Verification Method | Result |
| :--- | :--- | :--- | :---: |
| **VGA Mode 13h** | 320×200 resolution, 256 colors | BIOS mode change check | **PASS** |
| **Double Buffering** | Flicker-free back buffer blit | Video raster comparison | **PASS** |
| **Timer Hook (INT 08h)** | ~18.2 Hz steady tick, clock countdown | Timer frequency check | **PASS** |
| **Keyboard Hook (INT 09h)** | Simultaneous multi-key registration | Run + jump test | **PASS** |
| **Mario Running** | Shift increases max speed to 2.25 px/frame | Velocity clamping check | **PASS** |
| **Variable Jump** | Short hop on release, high jump on hold | Velocity cutoff check | **PASS** |
| **Tile Collision** | No wall or floor penetration | Bounding box tests | **PASS** |
| **Question Blocks** | Coin awards +200 pts; Mushroom spawns entity | Collision response test | **PASS** |
| **Brick Breaking** | Small Mario bounces; Super Mario shatters | Form verification check | **PASS** |
| **Super Mushroom** | Mario grows to 32px height; +1000 pts | State transition test | **PASS** |
| **Damage Demotion** | Super Mario demotes to Small with invulnerability | Collision test with Goomba | **PASS** |
| **Goomba Stomp** | Squishes into flat sprite for 15 frames | Enemy state verification | **PASS** |
| **Koopa Shell** | Stomp creates shell; kick slides shell | Shell velocity test | **PASS** |
| **Stomp Chain** | Progressive point multipliers up to 1-UP | Mid-air consecutive stomp test | **PASS** |
| **Camera Scroll** | Smooth tracking within middle third of screen | Horizontal motion test | **PASS** |
| **Flagpole Win** | Slides down pole, awards time bonus | Level completion test | **PASS** |
| **3 Lives & Game Over**| Death hop, life decrement, Game Over screen | Zero-life condition test | **PASS** |
| **Clean Shutdown** | Restores INT 08h, INT 09h, and text mode 03h | DOS prompt return test | **PASS** |

---

## 7. Challenges Encountered & Low-Level Solutions

1. **Stack Corruption Across Subroutine Calls**:
   - *Problem*: In initial prototyping, nested register pushes and subroutine register clobbering (`SI` and `DI` used by string rendering and block-fill routines) corrupted caller loops.
   - *Solution*: Strictly enforced callee-saved conventions on all core rendering routines (`fill_rect`, `draw_char`, `draw_dec`), saving and restoring `BP`, `SI`, and `DI`.

2. **Off-Screen Memory Corruption During Clipping**:
   - *Problem*: Sprites moving partially off the left screen edge ($X < 0$) or bottom edge ($Y \ge 200$) caused 16-bit address wrap-arounds, corrupting adjacent DOS memory.
   - *Solution*: Implemented rigorous coordinate clipping inside `fill_rect` that truncates width/height when coordinates cross screen boundaries $[0, 319]$ and $[0, 199]$.

3. **Short Jump Out of Range in NASM**:
   - *Problem*: In 16-bit Real Mode, conditional jump instructions (`je`, `jne`, `loop`) use signed 8-bit relative offsets ($-128$ to $+127$ bytes). Long procedures caused NASM assembly errors.
   - *Solution*: Replaced long-distance `loop` instructions with explicit `dec cx; jnz label` pairs and inverted local branch conditions where necessary.

---

## 8. Conclusion
The Super Mario Bros engine successfully fulfills all requirements outlined in the EL-2003 semester project specification. By directly manipulating video memory, programming the 8259 PIC, and implementing real-time physics and sprite collision detection in raw assembly, this project demonstrates a comprehensive understanding of computer architecture, memory segmentation, interrupt handling, and low-level software optimization.
