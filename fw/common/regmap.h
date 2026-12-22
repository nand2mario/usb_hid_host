/* regmap.h : MMIO register definitions for usb_hid_host2 (fused usb_sie_phy) */
#ifndef USB_HID_HOST2_REGMAP_H
#define USB_HID_HOST2_REGMAP_H

#include <stdint.h>
#include <stddef.h>

#define REG32(a) (*(volatile uint32_t *)(uintptr_t)(a))

/* Fused USB SIE+PHY Registers (0x1000_0000: 2 reads, 3 writes) */
#define USB_CTRL        REG32(0x10000000UL) /* W: [0]=reset, [1]=sof_en, [2]=root_fs */
#define USB_STAT        REG32(0x10000000UL) /* R: [0]=busy, [3:1]=res, [10:4]=rx_len, [12:11]=line, [13]=att, [14]=fs */
#define USB_DMA_ADDR    REG32(0x10000004UL) /* W: [12:0] BRAM byte address */
#define USB_TIMER       REG32(0x10000004UL) /* R: [9:0]=sof_us(0..999), [20:10]=ms_cnt(0..2047) */
#define USB_XFER        REG32(0x10000008UL) /* W: [0]=is_tx, [1]=fs, [2]=pre, [9:3]=tx_len */

/* USB_CTRL bits */
#define USB_CTRL_RESET      (1U << 0)
#define USB_CTRL_SOF_EN     (1U << 1)
#define USB_CTRL_ROOT_FS    (1U << 2)

/* USB_STAT / combined line status fields */
#define USB_STAT_BUSY       (1U << 0)
#define USB_STAT_RES(v)     (((v) >> 1) & 0x7U)
#define USB_STAT_RX_LEN(v)  (((v) >> 4) & 0x7FU)
#define USB_STAT_ATTACHED   (1U << 13)
#define USB_STAT_FS         (1U << 14)

/* Software transaction descriptor bits passed to usb_txn() */
#define USB_XFER_IN         (0U << 0)
#define USB_XFER_OUT        (1U << 0)
#define USB_XFER_SETUP      (2U << 0)
#define USB_XFER_DATA0      (0U << 2)
#define USB_XFER_DATA1      (1U << 2)
#define USB_XFER_LS         (0U << 3)
#define USB_XFER_FS         (1U << 3)
#define USB_XFER_PRE        (1U << 4)
#define USB_XFER_ADDR(a)    (((uint32_t)(a) & 0x7FU) << 5)
#define USB_XFER_ENDP(e)    (((uint32_t)(e) & 0x0FU) << 12)
#define USB_XFER_LEN(l)     (((uint32_t)(l) & 0x7FU) << 16)

#define USB_RES_ACK         0U
#define USB_RES_NAK         1U
#define USB_RES_STALL       2U
#define USB_RES_TIMEOUT     3U
#define USB_RES_CRC_ERR     4U
#define USB_RES_PID_ERR     5U

/* FPGA Output Registers (0x2000_0000) */
#define OUT_STATUS      REG32(0x20000000UL)
#define OUT_KBD0        REG32(0x20000004UL)
#define OUT_KBD1        REG32(0x20000008UL)
#define OUT_MOUSE0      REG32(0x2000000CUL)
#define OUT_MOUSE1      REG32(0x20000010UL)
#define OUT_PAD0        REG32(0x20000014UL)
#define OUT_PAD1        REG32(0x20000018UL) /* W: pad1 + pulse, R: pad_rumble[15:0] */
#define OUT_MIDI        REG32(0x2000001CUL)

/* Device type codes for OUT_STATUS[6:4] */
#define DEV_TYPE_NONE    0U
#define DEV_TYPE_KBD     1U
#define DEV_TYPE_MOUSE   2U
#define DEV_TYPE_PAD     3U
#define DEV_TYPE_XINPUT  4U
#define DEV_TYPE_MIDI    5U
#define DEV_TYPE_HUB     6U

/* Optional Debug UART (0x3000_0000) */
#define DBG_UART        REG32(0x30000000UL) /* W: tx byte, R[0]: tx_busy */

/* Unified {ms_cnt[10:0], sof_us[9:0]} timer helpers */
static inline uint16_t time_ms11(void) {
    return (uint16_t)((USB_TIMER >> 10) & 0x7FFU);
}

static inline uint16_t elapsed_ms(uint16_t start_ms) {
    return (uint16_t)((time_ms11() - start_ms) & 0x7FFU);
}

void delay_us(uint16_t us);
void delay_ms(uint16_t ms);
void mem_zero(void *dst, uint32_t n);

#if defined(CFG_UART_DBG) && CFG_UART_DBG
void dbg_putc(char c);
void dbg_str(const char *s);
void dbg_hex8(uint8_t v);
void dbg_hex16(uint16_t v);
#else
#define dbg_putc(c)   ((void)0)
#define dbg_str(s)    ((void)0)
#define dbg_hex8(v)   ((void)0)
#define dbg_hex16(v)  ((void)0)
#endif

#endif /* USB_HID_HOST2_REGMAP_H */
