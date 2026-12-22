/* usb_core.c : Compact USB 2.0 FS/LS host core with software-formatted Token/PID DMA */
#include "usb_core.h"
#if CFG_KBD || CFG_MOUSE || CFG_GAMEPAD
#include "usb_hid.h"
#endif
#if CFG_XINPUT
#include "usb_xinput.h"
#endif
#if CFG_MIDI
#include "usb_midi.h"
#endif
#if CFG_HUB
#include "usb_hub.h"
#endif

uint8_t    g_ep0_buf[EP0_BUF_SIZE];
usb_slot_t g_slots[MAX_SLOTS];
uint8_t    g_conerr = 0;

/* 68-byte zero-copy SIE DMA buffer:
 *   [0..2] = 3-byte Token {PID, addr|ep0, ep3:1|crc5}
 *   OUT/SETUP: [3] = DATA0/1 PID, [4..67] = payload (0..64B; HW shifts ~CRC16)
 *   IN:        [3..66] = received DATA0/1 payload written directly by HW DMA!
 */
static uint8_t s_pkt[68];

static uint8_t g_root_attached = 0;

void delay_us(uint16_t us) {
    uint16_t u0 = (uint16_t)(USB_TIMER & 0x3FFU);
    while (1) {
        uint16_t u = (uint16_t)(USB_TIMER & 0x3FFU);
        uint16_t d = (u >= u0) ? (uint16_t)(u - u0) : (uint16_t)(u + 1000U - u0);
        if (d >= us) break;
    }
}

void delay_ms(uint16_t ms) {
#ifdef SIM_FAST
    while (ms--) delay_us(10U);
#else
    uint16_t t0 = time_ms11();
    while (elapsed_ms(t0) < ms) { }
#endif
}

void mem_zero(void *dst, uint32_t n) {
    uint8_t *p = (uint8_t *)dst;
    while (n--) *p++ = 0;
}

#if defined(CFG_UART_DBG) && CFG_UART_DBG
void dbg_putc(char c) {
    while (DBG_UART & 1U) { }
    DBG_UART = (uint8_t)c;
}

void dbg_str(const char *s) {
    while (*s) {
        if (*s == '\n') dbg_putc('\r');
        dbg_putc(*s++);
    }
}

void dbg_hex8(uint8_t v) {
    static const char hx[] = "0123456789abcdef";
    dbg_putc(hx[(v >> 4) & 0xFU]);
    dbg_putc(hx[v & 0xFU]);
}

void dbg_hex16(uint16_t v) {
    dbg_hex8((uint8_t)(v >> 8));
    dbg_hex8((uint8_t)v);
}
#endif

/* Single-loop right-shifting USB CRC5 over 11-bit {ep[3:0], addr[6:0]} */
static uint8_t usb_crc5(uint16_t d) {
    uint8_t c = 0x1FU;
    for (uint8_t i = 0; i < 11U; i++) {
        uint8_t fb = (c ^ (uint8_t)d) & 1U;
        c = (uint8_t)((c >> 1) ^ (fb ? 0x14U : 0U));
        d >>= 1;
    }
    return (uint8_t)(c ^ 0x1FU);
}

uint32_t usb_txn(uint32_t desc, void *dma_buf, uint8_t *rx_len_out) {
    uint8_t  type   = (uint8_t)(desc & 3U);
    uint8_t  is_tx  = (type != 0U);
    uint8_t  tx_len = (uint8_t)((desc >> 16) & 0x7FU);
    uint16_t d11    = (uint16_t)((desc >> 5) & 0x7FFU);

    s_pkt[0] = (!is_tx) ? 0x69U : ((type == 1U) ? 0xE1U : 0x2DU);
    s_pkt[1] = (uint8_t)(d11 & 0xFFU);
    s_pkt[2] = (uint8_t)(((d11 >> 8) & 0x07U) | (usb_crc5(d11) << 3));

    if (is_tx) {
        s_pkt[3] = (desc & USB_XFER_DATA1) ? 0x4BU : 0xC3U;
        const uint8_t *src = (const uint8_t *)dma_buf;
        for (uint8_t i = 0; i < tx_len; i++) {
            s_pkt[4U + i] = src[i];
        }
    }

    USB_DMA_ADDR = (uint32_t)(uintptr_t)s_pkt;
    USB_XFER     = (uint32_t)is_tx |
                   ((desc >> 2) & 0x06U) |       /* [1]=fs, [2]=pre */
                   ((uint32_t)tx_len << 3);      /* [9:3]=tx_len */

    uint32_t st;
    do {
        st = USB_STAT;
    } while (st & USB_STAT_BUSY);

    uint8_t rxlen = (uint8_t)USB_STAT_RX_LEN(st);
    uint32_t res  = USB_STAT_RES(st);

    if (!is_tx) {
        if (rx_len_out) *rx_len_out = rxlen;
        if (dma_buf && res == USB_RES_ACK) {
            uint8_t *dst = (uint8_t *)dma_buf;
            for (uint8_t i = 0; i < rxlen; i++) {
                dst[i] = s_pkt[3U + i];
            }
        }
    }
    return res;
}

int usb_txn_retry(uint32_t desc, void *dma_buf, uint8_t *rx_len_out, uint16_t timeout_ms) {
    uint16_t t0 = time_ms11();
    uint8_t  err_cnt = 0;
    while (1) {
        uint32_t res = usb_txn(desc, dma_buf, rx_len_out);
        if (res == USB_RES_ACK)   return 0;
        if (res == USB_RES_STALL) return -2;
        if (!(USB_STAT & USB_STAT_ATTACHED)) return -3;
        if (elapsed_ms(t0) >= timeout_ms) return -(int)res;
        if (res == USB_RES_NAK) {
            delay_us(20);
        } else {
            if (++err_cnt >= 8U) return -(int)res;
            delay_ms(5);
        }
    }
}

int usb_slot_out(usb_slot_t *s, const void *buf, uint8_t len, uint16_t timeout_ms) {
    if (s->ep_out == 0) return -1;
    uint32_t xfer = USB_DEV_BASE(s->dev) | USB_XFER_OUT | USB_XFER_ENDP(s->ep_out) |
                    USB_XFER_LEN(len) | ((s->flags & SLOT_TOG_OUT) ? USB_XFER_DATA1 : USB_XFER_DATA0);
    int rc = usb_txn_retry(xfer, (void *)buf, NULL, timeout_ms);
    if (rc == 0) s->flags ^= SLOT_TOG_OUT;
    return rc;
}

static void usb_root_reset(uint8_t is_fs) {
    uint32_t fbit = is_fs ? USB_CTRL_ROOT_FS : 0U;
    USB_CTRL = USB_CTRL_RESET | fbit;
    delay_ms(50);
    USB_CTRL = USB_CTRL_SOF_EN | fbit;
    delay_ms(30);
}

int usb_ctrl_xfer(uint32_t dev, uint16_t req, uint16_t wVal, uint16_t wIdx,
                  uint16_t wLen, uint8_t *data_buf) {
    uint8_t setup[8];
    setup[0] = (uint8_t)(req & 0xFFU);
    setup[1] = (uint8_t)(req >> 8);
    setup[2] = (uint8_t)(wVal & 0xFFU);
    setup[3] = (uint8_t)(wVal >> 8);
    setup[4] = (uint8_t)(wIdx & 0xFFU);
    setup[5] = (uint8_t)(wIdx >> 8);
    setup[6] = (uint8_t)(wLen & 0xFFU);
    setup[7] = (uint8_t)(wLen >> 8);

    uint32_t base = USB_DEV_BASE(dev);
    uint8_t  mps0 = USB_DEV_MPS0(dev);
    uint16_t to_ms =
#ifdef SIM_FAST
        20U;
#else
        200U;
#endif

    int rc = usb_txn_retry(base | USB_XFER_SETUP | USB_XFER_LEN(8), setup, NULL, to_ms);
    if (rc < 0) return rc;

    uint8_t  dir_in = (setup[0] & 0x80U) != 0;
    uint16_t done   = 0;
    uint32_t tog    = USB_XFER_DATA1;

    if (wLen > 0 && data_buf) {
        while (done < wLen) {
            if (dir_in) {
                uint8_t rxlen = 0;
                rc = usb_txn_retry(base | USB_XFER_IN | tog, data_buf + done, &rxlen, to_ms);
                if (rc < 0) return rc;
                done += rxlen;
                if (rxlen < mps0) break;
            } else {
                uint8_t chunk = (uint8_t)((wLen - done > mps0) ? mps0 : (wLen - done));
                rc = usb_txn_retry(base | USB_XFER_OUT | tog | USB_XFER_LEN(chunk),
                                   data_buf + done, NULL, to_ms);
                if (rc < 0) return rc;
                done += chunk;
            }
            tog ^= USB_XFER_DATA1;
        }
    }

    uint32_t st_dir = (dir_in && wLen > 0) ? USB_XFER_OUT : USB_XFER_IN;
    rc = usb_txn_retry(base | st_dir | USB_XFER_DATA1, NULL, NULL, to_ms);
    return (rc < 0) ? rc : (int)done;
}

void usb_update_status(uint8_t latest_type, uint8_t latest_idx) {
    uint32_t conn = 0;
    for (uint8_t i = 0; i < MAX_SLOTS; i++) {
        if (g_slots[i].flags & SLOT_ACTIVE) conn |= (1U << i);
    }
    OUT_STATUS = (conn & 0xFU) |
                 (((uint32_t)latest_type & 0x7U) << 4) |
                 (((uint32_t)latest_idx & 0x3U) << 7) |
                 (((uint32_t)g_conerr & 1U) << 9);
}

void usb_clear_port_slots(uint8_t hub_port) {
    volatile uint32_t *out = (volatile uint32_t *)0x20000000UL;
    for (uint8_t i = 0; i < MAX_SLOTS; i++) {
        usb_slot_t *s = &g_slots[i];
        if ((s->flags & SLOT_ACTIVE) && (hub_port == 0xFFU || SLOT_PORT(s) == hub_port)) {
            uint8_t dt = s->dev_type;
            mem_zero(s, sizeof(*s));
            usb_update_status(dt, i);
            uint8_t reg = (dt == DEV_TYPE_KBD)   ? 1U :
                          (dt == DEV_TYPE_MOUSE) ? 3U :
                          (dt == DEV_TYPE_PAD || dt == DEV_TYPE_XINPUT) ? 5U : 0U;
            if (reg) { out[reg] = 0; out[reg + 1U] = 0; }
        }
    }
    usb_update_status(DEV_TYPE_NONE, 0);
}

void usb_clear_all_slots(void) {
    usb_clear_port_slots(0xFFU);
#if CFG_HUB
    usb_hub_reset_state();
#endif
}

uint16_t usb_map_bits15(uint32_t raw, const uint8_t *tbl) {
    uint16_t out = 0;
    for (uint8_t k = 0; k < 15; k++) {
        if ((raw >> tbl[k]) & 1U) out |= (uint16_t)(1U << k);
    }
    return out;
}

int usb_alloc_slot(void) {
    for (uint8_t i = 0; i < MAX_SLOTS; i++) {
        if (!(g_slots[i].flags & SLOT_ACTIVE)) {
            mem_zero(&g_slots[i], sizeof(g_slots[i]));
            return (int)i;
        }
    }
    return -1;
}

typedef struct {
    uint8_t  intf_num, cls, sub, proto, ep_in, ep_out, interval;
    uint16_t hid_rep_len;
} cand_intf_t;

static int usb_get_std_desc(uint32_t dev, uint16_t wVal, uint16_t len) {
    return usb_ctrl_xfer(dev, USB_REQ(0x80, 0x06), wVal, 0, len, g_ep0_buf);
}

int usb_enumerate_device(uint8_t new_addr, uint8_t is_fs, uint8_t use_pre, uint8_t hub_port) {
    uint32_t dev0 = USB_DEV(0, is_fs, use_pre, 8);

    int pr = usb_get_std_desc(dev0, 0x0100, 8);
    if (pr < 0) return -1;

    /* Tolerate empty probe packet (e.g., 8BitDo M30 2.4G receiver); 8B safe for all mps0 */
    uint8_t mps0 = (pr >= 8) ? g_ep0_buf[7] : 8U;
    if (mps0 < 8 || mps0 > 64) mps0 = 8;

    /* Windows/Linux-style 2nd bus reset on root port before SET_ADDRESS */
    if (hub_port == 0) usb_root_reset(is_fs);

    if (usb_ctrl_xfer(USB_DEV(0, is_fs, use_pre, mps0), USB_REQ(0x00, 0x05), new_addr, 0, 0, NULL) < 0)
        return -2;
    delay_ms(5);

    uint32_t dev = USB_DEV(new_addr, is_fs, use_pre, mps0);

    uint32_t vidpid = 0;
#if CFG_HUB || CFG_GAMEPAD || CFG_UART_DBG
    if (usb_get_std_desc(dev, 0x0100, 18) < 18) return -3;
    if (g_ep0_buf[7] >= 8 && g_ep0_buf[7] <= 64) {
        mps0 = g_ep0_buf[7];
        dev  = USB_DEV(new_addr, is_fs, use_pre, mps0);
    }
#if CFG_HUB || CFG_UART_DBG
    uint8_t dev_cls = g_ep0_buf[4];
#endif
    uint16_t vid = (uint16_t)g_ep0_buf[8] | ((uint16_t)g_ep0_buf[9] << 8);
    uint16_t pid = (uint16_t)g_ep0_buf[10] | ((uint16_t)g_ep0_buf[11] << 8);
    vidpid = ((uint32_t)vid << 16) | pid;
#if CFG_UART_DBG
    dbg_str("[ENUM] a="); dbg_hex8(new_addr);
    dbg_str(" "); dbg_hex16(vid); dbg_putc(':'); dbg_hex16(pid);
    dbg_str(" c="); dbg_hex8(dev_cls); dbg_str("\n");
#endif
#endif

    if (usb_get_std_desc(dev, 0x0200, 9) < 9) return -4;

    uint16_t total_len = (uint16_t)g_ep0_buf[2] | ((uint16_t)g_ep0_buf[3] << 8);
    uint8_t  cfg_val   = g_ep0_buf[5];
    if (total_len > EP0_BUF_SIZE) total_len = EP0_BUF_SIZE;

    int rc = usb_get_std_desc(dev, 0x0200, total_len);
    if (rc < 9) return -5;
    uint16_t cfg_len = (uint16_t)rc;

    if (usb_ctrl_xfer(dev, USB_REQ(0x00, 0x09), cfg_val, 0, 0, NULL) < 0) return -6;
    delay_ms(5);

#if CFG_HUB
    if (dev_cls == 0x09 && hub_port == 0) {
        return usb_hub_init(dev);
    }
#endif

    cand_intf_t cands[MAX_SLOTS];
    mem_zero(cands, sizeof(cands));
    int cur = -1;
    uint8_t n_cands = 0;

    uint16_t off = 0;
    while (off + 2 <= cfg_len) {
        uint8_t dlen  = g_ep0_buf[off];
        uint8_t dtype = g_ep0_buf[off + 1];
        if (dlen < 2 || off + dlen > cfg_len) break;

        if (dtype == 0x04 && dlen >= 9) {
            uint8_t icls = g_ep0_buf[off + 5], isub = g_ep0_buf[off + 6], iprot = g_ep0_buf[off + 7];
            cur = -1;
            if (g_ep0_buf[off + 3] == 0 && n_cands < MAX_SLOTS) {
                uint8_t want = 0;
#if CFG_KBD || CFG_MOUSE || CFG_GAMEPAD
                if (icls == 0x03) want = 1;
#endif
#if CFG_XINPUT
                if (icls == 0xFF && isub == 0x5D && (iprot == 0x01 || iprot == 0x81)) want = 1;
#endif
#if CFG_MIDI
                if (icls == 0x01 && isub == 0x03) want = 1;
#endif
                if (want) {
                    cur = n_cands++;
                    cands[cur].intf_num = g_ep0_buf[off + 2];
                    cands[cur].cls      = icls;
                    cands[cur].sub      = isub;
                    cands[cur].proto    = iprot;
                    cands[cur].interval = 8;
                }
            }
        } else if (dtype == 0x21 && dlen >= 9 && cur >= 0) {
            cands[cur].hid_rep_len = (uint16_t)g_ep0_buf[off + 7] | ((uint16_t)g_ep0_buf[off + 8] << 8);
        } else if (dtype == 0x05 && dlen >= 7 && cur >= 0) {
            uint8_t ep_addr = g_ep0_buf[off + 2];
            uint8_t attr    = g_ep0_buf[off + 3] & 3U;
            if (attr == 2 || attr == 3) {
                if (ep_addr & 0x80U) {
                    if (!cands[cur].ep_in) {
                        cands[cur].ep_in    = ep_addr & 0x0FU;
                        cands[cur].interval = g_ep0_buf[off + 6] ? g_ep0_buf[off + 6] : 4;
                    }
                } else if (!cands[cur].ep_out) {
                    cands[cur].ep_out = ep_addr & 0x0FU;
                }
            }
        }
        off += dlen;
    }

    int bound = 0;
    for (uint8_t i = 0; i < n_cands; i++) {
        if (!cands[i].ep_in) continue;
        int si = usb_alloc_slot();
        if (si < 0) break;

        usb_slot_t *s = &g_slots[si];
        s->dev          = dev;
        s->flags        = (uint8_t)(hub_port << SLOT_PORT_SHIFT);
        s->intf_num     = cands[i].intf_num;
        s->ep_in        = cands[i].ep_in;
        s->ep_out       = cands[i].ep_out;
        s->interval_ms  = cands[i].interval;
        s->last_poll_ms = time_ms11();

        int ok = 0;
#if CFG_XINPUT
        if (cands[i].cls == 0xFF) {
            s->dev_type = DEV_TYPE_XINPUT;
            ok = (usb_xinput_bind((uint8_t)si, s) == 0);
        } else
#endif
#if CFG_MIDI
        if (cands[i].cls == 0x01) {
            s->dev_type = DEV_TYPE_MIDI;
            ok = 1;
            dbg_str("[MIDI] s="); dbg_hex8((uint8_t)si); dbg_str("\n");
        } else
#endif
#if CFG_KBD || CFG_MOUSE || CFG_GAMEPAD
        if (cands[i].cls == 0x03) {
            ok = (usb_hid_bind(s, cands[i].sub, cands[i].proto, cands[i].hid_rep_len, vidpid) == 0);
        } else
#endif
        {
            (void)vidpid;
            ok = 0;
        }

        if (ok) {
            s->flags |= SLOT_ACTIVE;
            bound++;
            usb_update_status(s->dev_type, (uint8_t)si);
        }
    }

    return (bound > 0) ? 0 : -7;
}

void usb_host_poll(void) {
    uint32_t st  = USB_STAT;
    uint8_t  att = (st & USB_STAT_ATTACHED) ? 1U : 0U;

    if (att != g_root_attached) {
        g_root_attached = att;
        if (!att) {
            USB_CTRL = USB_CTRL_ROOT_FS;
            g_conerr = 0;
            usb_clear_all_slots();
            dbg_str("[USB] Disconn\n");
            return;
        }
        uint8_t root_fs = (st & USB_STAT_FS) ? 1U : 0U;
        dbg_str(root_fs ? "[USB] FS\n" : "[USB] LS\n");
        delay_ms(100);

        int er = -1;
        for (uint8_t attempt = 0; attempt < 2U; attempt++) {
            if (!(USB_STAT & USB_STAT_ATTACHED)) break;
            usb_root_reset(root_fs);
            er = usb_enumerate_device(1, root_fs, 0, 0);
            if (er == 0) break;
            delay_ms(100);
        }
        if (er < 0) {
            g_conerr = 1;
            usb_update_status(DEV_TYPE_NONE, 0);
            dbg_str("[USB] Fail "); dbg_hex8((uint8_t)(-er)); dbg_str("\n");
        } else {
            g_conerr = 0;
        }
        return;
    }

    if (!g_root_attached) return;

#if CFG_HUB
    usb_hub_poll();
#endif

    for (uint8_t i = 0; i < MAX_SLOTS; i++) {
        usb_slot_t *s = &g_slots[i];
        if (!(s->flags & SLOT_ACTIVE)) continue;

#if CFG_XINPUT
        if (s->dev_type == DEV_TYPE_XINPUT) {
            usb_xinput_poll_rumble(s);
        }
#endif

#ifdef SIM_FAST
        delay_us(50U);
#else
        if (elapsed_ms(s->last_poll_ms) < s->interval_ms) continue;
        s->last_poll_ms = time_ms11();
#endif

        /* Pass NULL dma_buf -> zero-copy receive directly in &s_pkt[3]! */
        uint8_t rxlen = 0;
        uint32_t desc = USB_DEV_BASE(s->dev) | USB_XFER_IN | USB_XFER_ENDP(s->ep_in) |
                        ((s->flags & SLOT_TOG_IN) ? USB_XFER_DATA1 : USB_XFER_DATA0);
        if (usb_txn(desc, NULL, &rxlen) == USB_RES_ACK && rxlen > 0) {
            const uint8_t *rx_buf = &s_pkt[3];
            s->flags ^= SLOT_TOG_IN;
            usb_update_status(s->dev_type, i);
#if CFG_UART_DBG
            {
                static uint32_t s_last_hash[MAX_SLOTS];
                uint32_t h = rxlen;
                for (uint8_t k = 0; k < rxlen; k++) h = ((h << 5) + h) ^ rx_buf[k];
                if (h != s_last_hash[i]) {
                    s_last_hash[i] = h;
                    dbg_str("[R"); dbg_hex8(i); dbg_str("] ");
                    uint8_t n = (rxlen > 12) ? 12 : rxlen;
                    for (uint8_t k = 0; k < n; k++) { dbg_hex8(rx_buf[k]); dbg_putc(' '); }
                    dbg_str("\n");
                }
            }
#endif
#if CFG_XINPUT
            if (s->dev_type == DEV_TYPE_XINPUT) {
                usb_xinput_handle_report(i, rx_buf, rxlen);
            } else
#endif
#if CFG_MIDI
            if (s->dev_type == DEV_TYPE_MIDI) {
                usb_midi_handle_packet(i, rx_buf, rxlen);
            } else
#endif
#if CFG_KBD || CFG_MOUSE || CFG_GAMEPAD
            {
                usb_hid_handle_report(i, s, rx_buf, rxlen);
            }
#else
            {
                (void)rx_buf;
            }
#endif
        }
    }
}
