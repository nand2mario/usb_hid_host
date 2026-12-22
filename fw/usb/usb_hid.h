/* usb_hid.h : Compact HID Boot + Report Descriptor Parser (Kbd / Mouse / Gamepad) */
#ifndef USB_HOST_MINI_HID_H
#define USB_HOST_MINI_HID_H

#include "usb_core.h"

int  usb_hid_bind(usb_slot_t *s, uint8_t subclass, uint8_t protocol, uint16_t report_desc_len, uint32_t vidpid);
void usb_hid_handle_report(uint8_t slot_idx, usb_slot_t *s, const uint8_t *buf, uint8_t len);

#endif /* USB_HOST_MINI_HID_H */
