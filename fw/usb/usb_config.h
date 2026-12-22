/* usb_config.h : Build-time feature selection for usb_hid_host (MINIMAL=0)
 * Override any flag on the compiler/make CLI (e.g. make fw CFG_MIDI=1 OPT=bram).
 * Disabled features are completely excluded from firmware BRAM.
 */
#ifndef USB_HOST_MINI_CONFIG_H
#define USB_HOST_MINI_CONFIG_H

/* Device classes (MIDI and UART debug are opt-in; others default ON) */
#ifndef CFG_KBD
#define CFG_KBD        1
#endif

#ifndef CFG_MOUSE
#define CFG_MOUSE      1
#endif

#ifndef CFG_GAMEPAD
#define CFG_GAMEPAD    1
#endif

#ifndef CFG_XINPUT
#define CFG_XINPUT     1
#endif

#ifndef CFG_HUB
#define CFG_HUB        1
#endif

#ifndef CFG_MIDI
#define CFG_MIDI       0
#endif

/* Fine-grained sub-features */
#ifndef CFG_HID_RDESC
#if CFG_GAMEPAD || CFG_MOUSE
#define CFG_HID_RDESC  1
#else
#define CFG_HID_RDESC  0
#endif
#endif

#ifndef CFG_RUMBLE
#if CFG_XINPUT
#define CFG_RUMBLE     1
#else
#define CFG_RUMBLE     0
#endif
#endif

#ifndef CFG_UART_DBG
#define CFG_UART_DBG   0
#endif

/* Active endpoint slot count: 4 with Hub, 2 without Hub (composite Kbd+Mouse), or 1 if single-class */
#ifndef MAX_SLOTS
#if CFG_HUB
#define MAX_SLOTS 4
#elif (CFG_KBD + CFG_MOUSE + CFG_GAMEPAD + CFG_XINPUT + CFG_MIDI) > 1
#define MAX_SLOTS 2
#else
#define MAX_SLOTS 1
#endif
#endif

/* Shared EP0 / descriptor / report DMA buffer size */
#ifndef EP0_BUF_SIZE
#define EP0_BUF_SIZE 192
#endif

#endif /* USB_HOST_MINI_CONFIG_H */
