/* usb_xinput.h : Wired Xbox 360 / XInput class driver (0xFF/0x5D/0x01) */
#ifndef USB_HOST_MINI_XINPUT_H
#define USB_HOST_MINI_XINPUT_H

#include "usb_core.h"

int  usb_xinput_bind(uint8_t slot_idx, usb_slot_t *s);
void usb_xinput_handle_report(uint8_t slot_idx, const uint8_t *buf, uint8_t len);
#if CFG_RUMBLE
void usb_xinput_poll_rumble(usb_slot_t *s);
#else
static inline void usb_xinput_poll_rumble(usb_slot_t *s) { (void)s; }
#endif

#endif /* USB_HOST_MINI_XINPUT_H */
