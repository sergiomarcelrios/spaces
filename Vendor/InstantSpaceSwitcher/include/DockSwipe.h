// Ported from jurplel/InstantSpaceSwitcher (MIT, see LICENSE) — Sources/ISS/ISS.c gesture posting.
#ifndef DOCKSWIPE_H
#define DOCKSWIPE_H
#include <stdbool.h>
/// Posts one synthetic Dock swipe (Began, Changed, Ended). right=true moves to the next Space on the cursor's display.
bool dockswipe_switch(bool right, double velocity);
/// True on macOS 27+ (IOHID payload augmentation path).
bool dockswipe_modern(void);
#endif
