/* usb_hub.h : Compact 1-level 4-port USB 2.0 FS Hub driver (class 0x09) */
#ifndef USB_HOST_MINI_HUB_H
#define USB_HOST_MINI_HUB_H

#include "usb_core.h"

int  usb_hub_init(uint32_t dev);
void usb_hub_reset_state(void);
void usb_hub_poll(void);

#endif /* USB_HOST_MINI_HUB_H */
