/* main.c : Entry point for usb_hid_host (v2) modular SERV firmware */
#include "usb_core.h"

int main(void) {
    USB_CTRL = USB_CTRL_ROOT_FS;
    usb_clear_all_slots();
    dbg_str("\n=== usb_hid_host v2 (SERV) ===\n");

    while (1) {
        usb_host_poll();
    }
    return 0;
}
