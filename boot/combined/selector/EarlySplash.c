/* SPDX-License-Identifier: BSD-2-Clause-Patent */
/* Draw only into the inherited ABL framebuffer; no clocks, GPIOs or MMIO. */
#include "BootSelect.h"
#include "EarlyKeys.h"

int PianoEarlySplashAllowed(const void *Fdt);

/* The freestanding renderer may lower aggregate initialization/copies to
 * these routines.  Volatile byte loops prevent recursive substitutions. */
void *memset(void *Target, int Value, unsigned long Bytes) {
  volatile unsigned char *P = Target;
  for (unsigned long I = 0; I < Bytes; ++I) P[I] = (unsigned char)Value;
  return Target;
}
void *memcpy(void *Target, const void *Source, unsigned long Bytes) {
  volatile unsigned char *To = Target;
  const unsigned char *From = Source;
  for (unsigned long I = 0; I < Bytes; ++I) To[I] = From[I];
  return Target;
}

#define FRAME_BASE 0xB8000000ULL
#define FRAME_WIDTH 1440U
#define FRAME_HEIGHT 3200U

/* Five-column vector pixel glyphs; bit0 is the top row. */
static const uint8_t mLetters[26][5] = {
  {0x7e,0x11,0x11,0x11,0x7e},{0x7f,0x49,0x49,0x49,0x36},{0x3e,0x41,0x41,0x41,0x22},
  {0x7f,0x41,0x41,0x22,0x1c},{0x7f,0x49,0x49,0x49,0x41},{0x7f,0x09,0x09,0x09,0x01},
  {0x3e,0x41,0x49,0x49,0x7a},{0x7f,0x08,0x08,0x08,0x7f},{0x00,0x41,0x7f,0x41,0x00},
  {0x20,0x40,0x41,0x3f,0x01},{0x7f,0x08,0x14,0x22,0x41},{0x7f,0x40,0x40,0x40,0x40},
  {0x7f,0x02,0x0c,0x02,0x7f},{0x7f,0x04,0x08,0x10,0x7f},{0x3e,0x41,0x41,0x41,0x3e},
  {0x7f,0x09,0x09,0x09,0x06},{0x3e,0x41,0x51,0x21,0x5e},{0x7f,0x09,0x19,0x29,0x46},
  {0x46,0x49,0x49,0x49,0x31},{0x01,0x01,0x7f,0x01,0x01},{0x3f,0x40,0x40,0x40,0x3f},
  {0x1f,0x20,0x40,0x20,0x1f},{0x3f,0x40,0x38,0x40,0x3f},{0x63,0x14,0x08,0x14,0x63},
  {0x07,0x08,0x70,0x08,0x07},{0x61,0x51,0x49,0x45,0x43}
};
static const uint8_t mDigits[10][5] = {
  {0x3e,0x51,0x49,0x45,0x3e},{0x00,0x42,0x7f,0x40,0x00},{0x42,0x61,0x51,0x49,0x46},
  {0x21,0x41,0x45,0x4b,0x31},{0x18,0x14,0x12,0x7f,0x10},{0x27,0x45,0x45,0x45,0x39},
  {0x3c,0x4a,0x49,0x49,0x30},{0x01,0x71,0x09,0x05,0x03},{0x36,0x49,0x49,0x49,0x36},
  {0x06,0x49,0x49,0x29,0x1e}
};

/* Clean only the cache lines covering a rectangle.  With SCTLR_EL1.C clear
 * the writes already reached memory, so this is just a barrier. */
static void FlushRect(uint32_t X, uint32_t Y, uint32_t W, uint32_t H) {
#if defined(__aarch64__)
  if (!W || !H) return;
  uint64_t Sctlr, Ctr;
  __asm__ volatile("mrs %0, sctlr_el1\n mrs %1, ctr_el0" : "=r"(Sctlr), "=r"(Ctr));
  if (Sctlr & (1ULL << 2)) {
    uint64_t Line = 4ULL << ((Ctr >> 16) & 15);
    uint64_t Start = FRAME_BASE + ((uint64_t)Y * FRAME_WIDTH + X) * 4;
    uint64_t End = Start + ((uint64_t)(H - 1) * FRAME_WIDTH + W) * 4;
    Start &= ~(Line - 1);
    for (uint64_t Address = Start; Address < End; Address += Line)
      __asm__ volatile("dc cvac, %0" :: "r"(Address) : "memory");
  }
  __asm__ volatile("dsb sy" ::: "memory");
#else
  (void)X; (void)Y; (void)W; (void)H;
#endif
}

static int CanDraw(const void *Fdt) {
#if defined(__aarch64__)
  uint64_t El, Sctlr;
  __asm__ volatile("mrs %0, CurrentEL" : "=r"(El));
  if (El != 4) return 0;
  __asm__ volatile("mrs %0, sctlr_el1" : "=r"(Sctlr));
  if (Sctlr & 1) return 0;
#endif
  return PianoEarlySplashAllowed(Fdt);
}

/* Two adjacent 32-bit pixels per store when the row address is 8-byte
 * aligned; the layout uses even X for every large rectangle. */
static void Rect(uint32_t X, uint32_t Y, uint32_t W, uint32_t H, uint32_t Rgb) {
  if (X >= FRAME_WIDTH || Y >= FRAME_HEIGHT || !W || !H ||
      W > FRAME_WIDTH - X || H > FRAME_HEIGHT - Y) return;
  uint64_t Color64 = ((uint64_t)Rgb << 32) | Rgb;
  for (uint32_t Row = Y; Row < Y + H; ++Row) {
    uint64_t Offset = (uint64_t)Row * FRAME_WIDTH + X;
    if (!(X & 1)) {
      volatile uint64_t *P64 = (volatile uint64_t *)(uintptr_t)(FRAME_BASE + Offset * 4);
      uint32_t Pairs = W >> 1;
      for (uint32_t I = 0; I < Pairs; ++I) P64[I] = Color64;
      if (W & 1) {
        volatile uint32_t *P32 = (volatile uint32_t *)(uintptr_t)(FRAME_BASE + (Offset + W - 1) * 4);
        *P32 = Rgb;
      }
    } else {
      volatile uint32_t *P32 = (volatile uint32_t *)(uintptr_t)(FRAME_BASE + Offset * 4);
      for (uint32_t I = 0; I < W; ++I) P32[I] = Rgb;
    }
  }
}

static void Text(const char *String, uint32_t X, uint32_t Y, uint32_t Scale, uint32_t Rgb) {
  for (uint32_t I = 0; String[I]; ++I) {
    uint8_t Ch = (uint8_t)String[I];
    const uint8_t *G = 0;
    if (Ch >= 'a' && Ch <= 'z') Ch = (uint8_t)(Ch - 'a' + 'A');
    if (Ch >= 'A' && Ch <= 'Z') G = mLetters[Ch - 'A'];
    else if (Ch >= '0' && Ch <= '9') G = mDigits[Ch - '0'];
    if (!G) continue;
    for (uint32_t Column = 0; Column < 5; ++Column)
      for (uint32_t Row = 0; Row < 7; ++Row)
        if (G[Column] & (1U << Row))
          Rect(X + (I * 6 + Column) * Scale, Y + Row * Scale, Scale, Scale, Rgb);
  }
}

/* Keep the ABL splash outside the panels; only the menu regions are white. */
static void DrawBackground(void) {
  Rect(0, 0, FRAME_WIDTH, FRAME_HEIGHT, 0xFFFFFF);
  Text("SELECT STARTUP", 140, 240, 8, 0x565B63);
  Text("XIAOMI 13 PRO", 140, 360, 5, 0x8A909A);
  FlushRect(0, 0, FRAME_WIDTH, FRAME_HEIGHT);
}

static void DrawItemsBase(void) {
  for (unsigned I = 0; I < 2; ++I) {
    uint32_t Y = 900 + I * 400;
    Rect(120, Y, 1200, 300, 0xE7EAF0);
    Rect(128, Y + 8, 1184, 284, 0xF8F9FB);
    Text(I ? "UEFI" : "ANDROID", 220, Y + 90, 12, 0x383D46);
  }
  FlushRect(120, 900, 1200, 300);
  FlushRect(120, 1300, 1200, 300);
}

/* Only the 8 px frame and the SELECTED label change on a selection move. */
static void DrawSelection(unsigned Target) {
  for (unsigned I = 0; I < 2; ++I) {
    int Selected = (Target != 0) == (I != 0);
    uint32_t Y = 900 + I * 400;
    uint32_t FrameColor = Selected ? 0x4273E2 : 0xE7EAF0;
    Rect(120, Y, 1200, 8, FrameColor);
    Rect(120, Y + 292, 1200, 8, FrameColor);
    Rect(120, Y, 8, 300, FrameColor);
    Rect(1312, Y, 8, 300, FrameColor);
    Rect(980, Y + 110, 288, 42, 0xF8F9FB);
    if (Selected) Text("SELECTED", 980, Y + 110, 6, 0x4273E2);
    FlushRect(120, Y, 1200, 8);
    FlushRect(120, Y + 292, 1200, 8);
    FlushRect(120, Y, 8, 300);
    FlushRect(1312, Y, 8, 300);
    FlushRect(980, Y + 110, 288, 42);
  }
}

static void DrawHints(int HaveKeys) {
  Rect(100, 2600, 1240, 450, 0xFFFFFF);
  Text(HaveKeys ? "VOL UP: ANDROID   VOL DOWN: UEFI" : "NO KEY INPUT - AUTO START",
       120, 2650, 5, 0x656B75);
  if (HaveKeys) {
    Text("POWER: CONFIRM", 120, 2780, 5, 0x656B75);
    Text("THIS CHOICE IS FOR THIS BOOT ONLY", 120, 2910, 5, 0x848A94);
  }
  FlushRect(100, 2600, 1240, 450);
}

static void DrawCountdown(unsigned Seconds, int Auto) {
  Rect(100, 2100, 1240, 260, 0xFFFFFF);
  if (Auto) {
    char Count[] = "AUTO START IN 5 SECONDS";
    Count[14] = (char)('0' + Seconds);
    Text(Count, 120, 2120, 6, 0x656B75);
    Rect(120, 2210, 1200, 10, 0xE9EDF3);
    if (Seconds) Rect(120, 2210, 240 * Seconds, 10, 0x4273E2);
    Text("DEFAULT: UEFI", 120, 2280, 5, 0x8A909A);
  } else {
    Text("AUTO START CANCELLED", 120, 2120, 6, 0x2254B5);
    Text("PRESS POWER TO CONFIRM", 120, 2280, 5, 0x8A909A);
  }
  FlushRect(100, 2100, 1240, 260);
}

static void DrawFinal(int Selected) {
  Rect(100, 2100, 1240, 260, 0xFFFFFF);
  Text(Selected ? "STARTING UEFI" : "STARTING ANDROID", 120, 2120, 8, 0x656B75);
  FlushRect(100, 2100, 1240, 260);
}

/* The picker already leaves its final "STARTING ..." frame; nothing to add. */
void PianoEarlyDrawSplash(const void *Fdt) {
  (void)Fdt;
}

unsigned PianoEarlyChoose(const void *Fdt, unsigned DefaultTarget) {
#if defined(__aarch64__)
  if (!CanDraw(Fdt)) return DefaultTarget;
  uint64_t Frequency = PianoEarlyFrequency();
  if (Frequency < 1000000 || Frequency > 2000000000ULL) return DefaultTarget;
  PIANO_EARLY_KEYS Keys;
  uint8_t Stable = 0, Candidate = 0, Now = 0;
  int HaveKeys = PianoEarlyKeysStart(Fdt, &Keys);
  if (HaveKeys && !PianoEarlyKeysSample(&Keys, &Stable)) HaveKeys = 0;
  Candidate = Stable;
  unsigned Selected = DefaultTarget, Seconds = 5, Shown = 5, Samples = 0;
  int Auto = 1;
  DrawBackground();
  DrawItemsBase();
  DrawSelection(Selected);
  DrawHints(HaveKeys);
  DrawCountdown(Seconds, Auto);
  /* Count five seconds after the first frame has reached memory. */
  uint64_t Start = PianoEarlyCounter(), Deadline = Start + Frequency * 5;
  uint64_t LastPoll = Start, PowerPressed = 0;
  /* ABL's power-on key may still be held.  Initial held keys never select or
   * confirm.  Require fresh debounced edges after the initial snapshot. */
  for (;;) {
    uint64_t NowTicks = PianoEarlyCounter();
    if (Auto && NowTicks >= Deadline) break;
    if (Auto) {
      Seconds = (unsigned)((Deadline - NowTicks + Frequency - 1) / Frequency);
      if (Seconds != Shown) { Shown = Seconds; DrawCountdown(Seconds, Auto); }
    }
    if (HaveKeys && NowTicks - LastPoll >= Frequency / 50) {
      LastPoll = NowTicks;
      if (!PianoEarlyKeysSample(&Keys, &Now)) {
        HaveKeys = 0;
        DrawHints(0);
        if (!Auto) { Auto = 1; Shown = Seconds = 5; Deadline = NowTicks + Frequency * 5; }
        DrawCountdown(Seconds, Auto);
        continue;
      }
      if (Now != Candidate) { Candidate = Now; Samples = 1; continue; }
      if (Samples < 2) ++Samples;
      if (Samples < 2 || Stable == Now) continue;
      uint8_t Pressed = Now & ~Stable, Released = Stable & ~Now;
      /* Chords remain reserved for the OEM paths. */
      if (!(Now & PIANO_EARLY_KEY_POWER) &&
          (Now & (PIANO_EARLY_KEY_UP | PIANO_EARLY_KEY_DOWN)) !=
              (PIANO_EARLY_KEY_UP | PIANO_EARLY_KEY_DOWN)) {
        if (Pressed & (PIANO_EARLY_KEY_UP | PIANO_EARLY_KEY_DOWN)) {
          if (Pressed & PIANO_EARLY_KEY_UP) Selected = PIANO_SELECT_NORMAL;
          if (Pressed & PIANO_EARLY_KEY_DOWN) Selected = PIANO_SELECT_RECOVERY;
          /* A deliberate choice cancels the automatic start; only Power
           * confirms from here on. */
          if (Auto) { Auto = 0; DrawCountdown(0, 0); }
          DrawSelection(Selected);
        }
      }
      if (Pressed & PIANO_EARLY_KEY_POWER) PowerPressed = NowTicks;
      if ((Released & PIANO_EARLY_KEY_POWER) && PowerPressed &&
          NowTicks - PowerPressed < Frequency &&
          !(Now & (PIANO_EARLY_KEY_UP | PIANO_EARLY_KEY_DOWN))) break;
      Stable = Now;
    }
    __asm__ volatile("yield");
  }
  DrawFinal(Selected);
  return Selected;
#else
  (void)Fdt;
  return DefaultTarget;
#endif
}
