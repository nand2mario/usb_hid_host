/* usb_xinput.c : Wired Xbox 360 / XInput driver (0xFF/0x5D/0x01) */
#include "usb_xinput.h"

#if CFG_XINPUT

#if CFG_RUMBLE
static uint16_t g_last_rumble = 0;
#endif

int usb_xinput_bind(uint8_t slot_idx, usb_slot_t *s) {
#if CFG_RUMBLE
    g_last_rumble = 0;
#endif
    dbg_str("[XBOX] s="); dbg_hex8(slot_idx); dbg_str("\n");

    uint8_t led_cmd[3] = { 0x01, 0x03, (uint8_t)(0x06U + (slot_idx & 3U)) };
    (void)usb_slot_out(s, led_cmd, 3,
#ifdef SIM_FAST
        10U
#else
        100U
#endif
    );
    /* Optional Linux xpad.c magic init read required by some third-party Xbox 360 clones */
    (void)usb_ctrl_xfer(s->dev, USB_REQ(0xC1, 0x01), 0x0100, 0, 20, g_ep0_buf);
    return 0;
}

void usb_xinput_handle_report(uint8_t slot_idx, const uint8_t *buf, uint8_t len) {
    (void)slot_idx;
    if (len < 14 || buf[0] != 0x00 || buf[1] != 0x14) return;

    static const uint8_t xb_bits[15] = { 3, 2, 1, 0, 12, 13, 14, 15, 8, 9, 5, 4, 10, 6, 7 };
    uint16_t m = usb_map_bits15((uint32_t)buf[2] | ((uint32_t)buf[3] << 8), xb_bits);

    OUT_PAD0 = (uint32_t)buf[7] | ((uint32_t)buf[9] << 8) |
               (((uint32_t)m & 0x0FU) << 16) | (((uint32_t)(m >> 3) & 0xFFEU) << 20);
    OUT_PAD1 = (uint32_t)buf[11] | ((uint32_t)buf[13] << 8) |
               ((uint32_t)buf[4] << 16) | ((uint32_t)buf[5] << 24);
}

#if CFG_RUMBLE
void usb_xinput_poll_rumble(usb_slot_t *s) {
    uint16_t r = (uint16_t)(OUT_PAD1 & 0xFFFFU);
    if (r == g_last_rumble) return;
    g_last_rumble = r;

    uint8_t cmd[8] = { 0x00, 0x08, 0x00, (uint8_t)(r >> 8), (uint8_t)(r & 0xFFU), 0, 0, 0 };
    (void)usb_slot_out(s, cmd, 8, 5U);
}
#endif

#endif /* CFG_XINPUT */
