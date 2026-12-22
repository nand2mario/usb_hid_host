/* usb_hid.c : Compact HID Boot + Report Descriptor Parser (Kbd / Mouse / Gamepad) */
#include "usb_hid.h"

#if CFG_KBD || CFG_MOUSE || CFG_GAMEPAD

#if CFG_HID_RDESC && (CFG_GAMEPAD || CFG_MOUSE)
static int32_t hid_extract_bits(const uint8_t *buf, uint8_t len, uint16_t bit_off, uint8_t bit_size, uint8_t is_signed) {
    if (bit_size == 0 || bit_size > 16) return 0;
    uint32_t raw = 0;
    for (uint8_t i = 0; i < bit_size; i++) {
        uint16_t b = (uint16_t)(bit_off + i);
        uint8_t  byte_i = (uint8_t)(b >> 3);
        if (byte_i < len && ((buf[byte_i] >> (b & 7U)) & 1U)) {
            raw |= (1UL << i);
        }
    }
    if (is_signed && (raw & (1UL << (bit_size - 1U)))) {
        raw |= (~0UL << bit_size);
    }
    return (int32_t)raw;
}

static int8_t hid_axis_to_s8(const uint8_t *buf, uint8_t len, hid_field_t f) {
    uint8_t sz = HID_F_SZ(f);
    if (sz == 0) return 0;
    uint8_t sgn = HID_F_SGN(f);
    int32_t v = hid_extract_bits(buf, len, HID_F_OFF(f), sz, sgn);
    if (sz > 8) v >>= (sz - 8);
    else if (sz < 8) v <<= (8 - sz);
    if (!sgn) v -= 128;
    return (int8_t)v;
}

static uint8_t hid_parse_report_desc(const uint8_t *rd, uint16_t rlen, hid_map_t *m) {
    mem_zero(m, sizeof(*m));

    uint16_t usage_page = 0, bit_pos = 0;
    uint8_t  u_min = 0, u_max = 0, log_neg = 0;
    uint8_t  rep_size = 0, rep_count = 0, top_usage = 0, in_app_col = 0;
    uint8_t  n_usages = 0, has_u_range = 0;
    uint8_t  usages[8];

    uint16_t i = 0;
    while (i < rlen) {
        uint8_t hdr = rd[i++];
        if (hdr == 0xFE) {
            if (i + 2 > rlen) break;
            i += (uint16_t)(2 + rd[i]);
            continue;
        }
        uint8_t dsz = hdr & 3U;
        if (dsz == 3U) dsz = 4U;
        if (i + dsz > rlen) break;

        uint16_t uval = (dsz >= 1) ? rd[i] : 0U;
        if (dsz >= 2) uval |= ((uint16_t)rd[i + 1U] << 8);
        uint8_t is_neg = (dsz > 0 && (rd[i + dsz - 1U] & 0x80U)) ? 1U : 0U;
        i += dsz;

        uint8_t tag = hdr & 0xFCU;
        if (tag == 0x04)      usage_page = (uint16_t)uval;
        else if (tag == 0x14) log_neg    = is_neg;
        else if (tag == 0x74) rep_size   = (uint8_t)uval;
        else if (tag == 0x94) rep_count  = (uint8_t)uval;
        else if (tag == 0x84) {
            if (m->report_id == 0) { m->report_id = (uint8_t)uval; bit_pos = 0; }
            else break;
        } else if (tag == 0x08) {
            if (!in_app_col && usage_page == 0x01 && top_usage == 0) top_usage = (uint8_t)uval;
            if (n_usages < 8) usages[n_usages++] = (uint8_t)uval;
        } else if (tag == 0x18) { u_min = (uint8_t)uval; has_u_range = 1; }
        else if (tag == 0x28)   { u_max = (uint8_t)uval; }
        else if (tag == 0xA0)   { if (uval == 1) in_app_col = 1; n_usages = 0; has_u_range = 0; }
        else if (tag == 0x80) {
            uint16_t cur_bit = bit_pos;
            if (!(uval & 1U)) {
                if (usage_page == 0x09 && m->btn_count == 0) {
                    m->btn_bit_off = bit_pos;
                    m->btn_count   = (rep_count > 12) ? 12 : rep_count;
                } else if (usage_page == 0x01) {
                    static const uint8_t u_slot[10] = { 0, 1, 2, 2, 3, 3, 6, 6, 4, 5 };
                    for (uint8_t c = 0; c < rep_count; c++) {
                        uint8_t u = (c < n_usages) ? usages[c] :
                                    (has_u_range && (uint8_t)(u_min + c) <= u_max) ? (uint8_t)(u_min + c) : 0;
                        if (u >= 0x30 && u <= 0x39) {
                            uint8_t fi = u_slot[u - 0x30];
                            if (fi < 6 && !m->f[fi])
                                m->f[fi] = HID_FIELD(cur_bit, rep_size, log_neg);
                        }
                        cur_bit = (uint16_t)(cur_bit + rep_size);
                    }
                }
            }
            /* Advance bit_pos without multiply (avoids __mulsi3) */
            for (uint8_t c = 0; c < rep_count; c++) bit_pos = (uint16_t)(bit_pos + rep_size);
            n_usages = 0; has_u_range = 0;
        } else if (tag == 0xC0 || tag == 0x90 || tag == 0xB0) {
            n_usages = 0; has_u_range = 0;
        }
    }

    if (m->btn_count || m->f[HF_X] || m->f[HF_HAT]) m->parsed = 1;
    return top_usage;
}
#endif

int usb_hid_bind(usb_slot_t *s, uint8_t subclass, uint8_t protocol, uint16_t report_desc_len, uint32_t vidpid) {
    /* SET_IDLE(0) */
    (void)usb_ctrl_xfer(s->dev, USB_REQ(0x21, 0x0A), 0, s->intf_num, 0, NULL);

#if CFG_GAMEPAD
    /* Nintendo Switch Pro / 8BitDo Switch mode (057e:2009): send USB NO_TIMEOUT wake command */
    if (vidpid == 0x057E2009UL) {
        static const uint8_t cmd[2] = { 0x80, 0x04 };
        s->dev_type = DEV_TYPE_PAD;
        s->flags   |= SLOT_SWITCH_PRO;
        (void)usb_slot_out(s, cmd, 2, 20U);
        dbg_str("[HID] SWP\n");
        return 0;
    }
#else
    (void)vidpid;
#endif

#if CFG_KBD || CFG_MOUSE
    if (
#if CFG_KBD
        protocol == 1
#if CFG_MOUSE
        ||
#endif
#endif
#if CFG_MOUSE
        protocol == 2
#endif
    ) {
        if (subclass == 1) {
            (void)usb_ctrl_xfer(s->dev, USB_REQ(0x21, 0x0B), 0, s->intf_num, 0, NULL);
        }
        s->dev_type = (protocol == 1) ? DEV_TYPE_KBD : DEV_TYPE_MOUSE;
        dbg_str(protocol == 1 ? "[HID] KBD\n" : "[HID] MSE\n");
        return 0;
    }
#endif

#if CFG_GAMEPAD || CFG_MOUSE
    uint8_t top_usage = 0;
#if CFG_HID_RDESC
    if (report_desc_len > 0) {
        uint16_t rlen = (report_desc_len > EP0_BUF_SIZE) ? EP0_BUF_SIZE : report_desc_len;
        int rc = usb_ctrl_xfer(s->dev, USB_REQ(0x81, 0x06), 0x2200, s->intf_num, rlen, g_ep0_buf);
        if (rc > 4) top_usage = hid_parse_report_desc(g_ep0_buf, (uint16_t)rc, &s->hmap);
    }
#else
    (void)report_desc_len;
#endif
#if CFG_MOUSE
    if (top_usage == 0x02) {
        s->dev_type = DEV_TYPE_MOUSE;
        dbg_str("[HID] MSE\n");
        return 0;
    }
#endif
#if CFG_GAMEPAD
    if (top_usage == 0x04 || top_usage == 0x05 || top_usage == 0x00) {
        s->dev_type = DEV_TYPE_PAD;
        dbg_str("[HID] PAD\n");
        return 0;
    }
#endif
#else
    (void)subclass; (void)protocol; (void)report_desc_len;
#endif
    return -1;
}

void usb_hid_handle_report(uint8_t slot_idx, usb_slot_t *s, const uint8_t *buf, uint8_t len) {
    (void)slot_idx;

#if CFG_KBD
    if (s->dev_type == DEV_TYPE_KBD && len >= 8) {
        OUT_KBD0 = (uint32_t)buf[0] | ((uint32_t)buf[2] << 8) |
                   ((uint32_t)buf[3] << 16) | ((uint32_t)buf[4] << 24);
        OUT_KBD1 = (uint32_t)buf[5] | ((uint32_t)buf[6] << 8) | ((uint32_t)buf[7] << 16);
        return;
    }
#endif

#if CFG_MOUSE
    if (s->dev_type == DEV_TYPE_MOUSE && len >= 3) {
        uint8_t btn;
        int16_t dx, dy;
        int8_t  wh = 0;

#if CFG_HID_RDESC
        if (s->hmap.parsed) {
            if (s->hmap.report_id) { if (buf[0] != s->hmap.report_id) return; buf++; len--; }
            btn = (uint8_t)hid_extract_bits(buf, len, s->hmap.btn_bit_off, s->hmap.btn_count, 0);
            dx  = (int16_t)hid_extract_bits(buf, len, HID_F_OFF(s->hmap.f[HF_X]), HID_F_SZ(s->hmap.f[HF_X]), 1);
            dy  = (int16_t)hid_extract_bits(buf, len, HID_F_OFF(s->hmap.f[HF_Y]), HID_F_SZ(s->hmap.f[HF_Y]), 1);
            if (s->hmap.f[HF_WHEEL])
                wh = (int8_t)hid_extract_bits(buf, len, HID_F_OFF(s->hmap.f[HF_WHEEL]), HID_F_SZ(s->hmap.f[HF_WHEEL]), 1);
        } else
#endif
        {
            btn = buf[0];
            dx  = (int8_t)buf[1];
            dy  = (int8_t)buf[2];
            if (len >= 4) wh = (int8_t)buf[3];
        }

        OUT_MOUSE0 = (uint32_t)btn |
                     (((uint32_t)(uint16_t)dx & 0xFFFU) << 8) |
                     (((uint32_t)(uint16_t)dy & 0xFFFU) << 20);
        OUT_MOUSE1 = (uint32_t)(uint8_t)wh;
        return;
    }
#endif

#if CFG_GAMEPAD
    if (s->dev_type == DEV_TYPE_PAD && len >= 4) {
        int8_t   lx = 0, ly = 0, rx = 0, ry = 0;
        uint8_t  dpad = 0, lt = 0, rt = 0;
        uint16_t btns = 0;

        uint8_t has_hat = 0;

        if (s->flags & SLOT_SWITCH_PRO) {
            if (len < 12 || buf[0] != 0x30) return;
            has_hat = 1;
            /* Packed 12-bit sticks -> signed 8-bit (Switch Y is up-positive -> invert to down-positive) */
            lx = (int8_t)((uint8_t)((buf[6] >> 4) | (buf[7] << 4)) ^ 0x80U);
            ly = (int8_t)(~(uint8_t)(buf[8] ^ 0x80U));
            rx = (int8_t)((uint8_t)((buf[9] >> 4) | (buf[10] << 4)) ^ 0x80U);
            ry = (int8_t)(~(uint8_t)(buf[11] ^ 0x80U));
            uint32_t raw = (uint32_t)buf[3] | ((uint32_t)buf[4] << 8) | ((uint32_t)buf[5] << 16);
            static const uint8_t sw_bits[15] = { 18, 19, 16, 17, 3, 2, 1, 0, 22, 6, 8, 9, 12, 11, 10 };
            uint16_t mapped = usb_map_bits15(raw, sw_bits);
            dpad = (uint8_t)(mapped & 0x0FU);
            btns = (uint16_t)((mapped >> 3) & 0xFFEU);
            if (buf[5] & 0x80U) lt = 255U;
            if (buf[3] & 0x80U) rt = 255U;
        } else
#if CFG_HID_RDESC
        if (s->hmap.parsed) {
            if (s->hmap.report_id) { if (buf[0] != s->hmap.report_id) return; buf++; len--; }
            lx   = hid_axis_to_s8(buf, len, s->hmap.f[HF_X]);
            ly   = hid_axis_to_s8(buf, len, s->hmap.f[HF_Y]);
            rx   = hid_axis_to_s8(buf, len, s->hmap.f[HF_RX]);
            ry   = hid_axis_to_s8(buf, len, s->hmap.f[HF_RY]);
            btns = (uint16_t)hid_extract_bits(buf, len, s->hmap.btn_bit_off, s->hmap.btn_count, 0);

            if (s->hmap.f[HF_HAT]) {
                has_hat = 1;
                uint8_t hat = (uint8_t)hid_extract_bits(buf, len, HID_F_OFF(s->hmap.f[HF_HAT]), HID_F_SZ(s->hmap.f[HF_HAT]), 0);
                static const uint8_t hat_lut[8] = { 0x8, 0x9, 0x1, 0x5, 0x4, 0x6, 0x2, 0xA };
                if (hat < 8) dpad = hat_lut[hat];
            }
        } else
#endif
        if (len >= 7) {
            lx   = (int8_t)(buf[3] ^ 0x80U);
            ly   = (int8_t)(buf[4] ^ 0x80U);
            btns = (uint16_t)((buf[5] >> 4) | ((uint16_t)buf[6] << 4));
        }

        if (!has_hat) {
            if (lx < -64) dpad |= 0x2; else if (lx > 64) dpad |= 0x1;
            if (ly < -64) dpad |= 0x8; else if (ly > 64) dpad |= 0x4;
        }

        OUT_PAD0 = (uint32_t)(uint8_t)lx | ((uint32_t)(uint8_t)ly << 8) |
                   ((uint32_t)(dpad & 0xFU) << 16) | ((uint32_t)(btns & 0xFFFU) << 20);
        OUT_PAD1 = (uint32_t)(uint8_t)rx | ((uint32_t)(uint8_t)ry << 8) |
                   ((uint32_t)lt << 16) | ((uint32_t)rt << 24);
    }
#endif
}

#endif /* CFG_KBD || CFG_MOUSE || CFG_GAMEPAD */
