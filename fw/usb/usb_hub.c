/* usb_hub.c : Compact 1-level 4-port USB 2.0 FS Hub driver (class 0x09) */
#include "usb_hub.h"

#if CFG_HUB

#define HUB_FEAT_PORT_ENABLE     1U
#define HUB_FEAT_PORT_RESET      4U
#define HUB_FEAT_PORT_POWER      8U
#define HUB_FEAT_C_PORT_CONN     16U
#define HUB_FEAT_C_PORT_RESET    20U

static uint32_t g_hub_dev     = 0;
static uint16_t g_hub_last_ms = 0;
static uint8_t  g_hub_nports  = 0; /* 0 = inactive */
static uint8_t  g_hub_pconn   = 0;

static void hub_port_feat(uint8_t req, uint8_t feat, uint8_t p) {
    (void)usb_ctrl_xfer(g_hub_dev, USB_REQ(0x23, req), feat, p, 0, NULL);
}

void usb_hub_reset_state(void) {
    g_hub_nports = 0;
    g_hub_pconn  = 0;
}

int usb_hub_init(uint32_t dev) {
    if (usb_ctrl_xfer(dev, USB_REQ(0xA0, 0x06), 0x2900, 0, 9, g_ep0_buf) < 7) return -1;

    uint8_t nports = g_ep0_buf[2];
    if (nports == 0) return -2;
    if (nports > 4) nports = 4;

    g_hub_dev     = dev;
    g_hub_nports  = nports;
    g_hub_pconn   = 0;
    g_hub_last_ms = time_ms11();

    for (uint8_t p = 1; p <= nports; p++) hub_port_feat(0x03, HUB_FEAT_PORT_POWER, p);
    delay_ms(50);

    usb_update_status(DEV_TYPE_HUB, 0);
    dbg_str("[HUB] p="); dbg_hex8(nports); dbg_str("\n");
    return 0;
}

void usb_hub_poll(void) {
    if (!g_hub_nports) return;

#ifndef SIM_FAST
    if (elapsed_ms(g_hub_last_ms) < 50U) return;
    g_hub_last_ms = time_ms11();
#endif

    for (uint8_t p = 1; p <= g_hub_nports; p++) {
        uint8_t st_buf[4];
        if (usb_ctrl_xfer(g_hub_dev, USB_REQ(0xA3, 0x00), 0, p, 4, st_buf) < 4) continue;

        uint8_t pmask   = (uint8_t)(1U << (p - 1U));
        uint8_t is_conn = st_buf[0] & 1U;

        if (st_buf[2] & 1U) hub_port_feat(0x01, HUB_FEAT_C_PORT_CONN, p);

        if (is_conn && !(g_hub_pconn & pmask)) {
            hub_port_feat(0x03, HUB_FEAT_PORT_RESET, p);
            delay_ms(30);
            hub_port_feat(0x01, HUB_FEAT_C_PORT_RESET, p);

            if (usb_ctrl_xfer(g_hub_dev, USB_REQ(0xA3, 0x00), 0, p, 4, st_buf) >= 4) {
                uint8_t is_ls   = (st_buf[1] & 0x02U) ? 1U : 0U;
                uint8_t hub_fs  = (g_hub_dev & USB_XFER_FS) ? 1U : 0U;
                delay_ms(10);
                if (usb_enumerate_device((uint8_t)(p + 1U), is_ls ? 0U : 1U, (hub_fs && is_ls) ? 1U : 0U, p) == 0) {
                    g_hub_pconn |= pmask;
                } else {
                    hub_port_feat(0x01, HUB_FEAT_PORT_ENABLE, p); /* Only one device may wait at address 0 */
                }
            }
        } else if (!is_conn && (g_hub_pconn & pmask)) {
            g_hub_pconn &= (uint8_t)~pmask;
            usb_clear_port_slots(p);
        }
    }
}

#endif /* CFG_HUB */
