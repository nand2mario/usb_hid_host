/* usb_core.h : Compact modular USB 2.0 FS/LS host core for usb_hid_host2 */
#ifndef USB_HOST_MINI_CORE_H
#define USB_HOST_MINI_CORE_H

#include "regmap.h"
#include "usb_config.h"

/* Compact packed device handle (bits [11:3] match USB_XFER hardware layout directly!) */
#define USB_DEV(addr, fs, pre, mps0) \
    (((fs) ? USB_XFER_FS : 0U) | ((pre) ? USB_XFER_PRE : 0U) | \
     USB_XFER_ADDR(addr) | ((uint32_t)(mps0) << 24))
#define USB_DEV_BASE(d)    ((d) & 0x0FF8U)
#define USB_DEV_MPS0(d)    ((uint8_t)((d) >> 24))
#define USB_REQ(bm, b)     ((uint16_t)((bm) | ((uint16_t)(b) << 8)))

/* Packed 16-bit HID field locator: [15]=signed, [14:10]=bit_size(0..31), [9:0]=bit_off(0..1023) */
typedef uint16_t hid_field_t;
#define HID_FIELD(off, sz, sgn) \
    ((uint16_t)(((off) & 0x3FFU) | (((uint16_t)(sz) & 0x1FU) << 10) | ((sgn) ? 0x8000U : 0U)))
#define HID_F_OFF(f)  ((uint16_t)((f) & 0x3FFU))
#define HID_F_SZ(f)   ((uint8_t)(((f) >> 10) & 0x1FU))
#define HID_F_SGN(f)  ((uint8_t)((f) >> 15))

enum { HF_X = 0, HF_Y = 1, HF_RX = 2, HF_RY = 3, HF_WHEEL = 4, HF_HAT = 5 };

typedef struct {
    hid_field_t f[6];
    uint16_t    btn_bit_off;
    uint8_t     btn_count;
    uint8_t     report_id;
    uint8_t     parsed;
} hid_map_t;

/* Slot flags bitfield */
#define SLOT_ACTIVE      (1U << 0)
#define SLOT_TOG_IN      (1U << 1)
#define SLOT_TOG_OUT     (1U << 2)
#define SLOT_PORT_SHIFT  3U
#define SLOT_PORT(s)     (((s)->flags >> SLOT_PORT_SHIFT) & 7U)
#define SLOT_SWITCH_PRO  (1U << 6)

/* Active device / interface endpoint slot */
typedef struct {
    uint32_t dev;          /* USB_DEV(addr, is_fs, use_pre, mps0) */
    uint16_t last_poll_ms; /* 11-bit ms_cnt timestamp */
    uint8_t  flags;        /* SLOT_ACTIVE | SLOT_TOG_IN | SLOT_TOG_OUT | hub_port[5:3] */
    uint8_t  dev_type;     /* DEV_TYPE_* */
    uint8_t  intf_num;
    uint8_t  ep_in;        /* IN endpoint number (1..15) */
    uint8_t  ep_out;       /* Optional OUT endpoint number (1..15) */
    uint8_t  interval_ms;  /* Poll interval in ms */
#if CFG_HID_RDESC && (CFG_GAMEPAD || CFG_MOUSE)
    hid_map_t hmap;
#endif
} usb_slot_t;

/* Shared DMA buffers */
extern uint8_t    g_ep0_buf[EP0_BUF_SIZE];
extern usb_slot_t g_slots[MAX_SLOTS];
extern uint8_t    g_conerr;

/* Low-level atomic SIE transaction helpers (<=6 args -> zero RISC-V stack spills) */
uint32_t usb_txn(uint32_t desc, void *dma_buf, uint8_t *rx_len_out);
int      usb_txn_retry(uint32_t desc, void *dma_buf, uint8_t *rx_len_out, uint16_t timeout_ms);
int      usb_slot_out(usb_slot_t *s, const void *buf, uint8_t len, uint16_t timeout_ms);
int      usb_ctrl_xfer(uint32_t dev, uint16_t req, uint16_t wVal, uint16_t wIdx,
                       uint16_t wLen, uint8_t *data_buf);

/* Slot & status management */
void     usb_clear_all_slots(void);
void     usb_clear_port_slots(uint8_t hub_port);
int      usb_alloc_slot(void);
void     usb_update_status(uint8_t latest_type, uint8_t latest_idx);
uint16_t usb_map_bits15(uint32_t raw, const uint8_t *tbl);

/* Enumeration & main poll */
int  usb_enumerate_device(uint8_t new_addr, uint8_t is_fs, uint8_t use_pre, uint8_t hub_port);
void usb_host_poll(void);

#endif /* USB_HOST_MINI_CORE_H */
