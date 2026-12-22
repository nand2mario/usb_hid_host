/* usb_midi.c : USB Audio/MIDIStreaming class driver (0x01/0x03) */
#include "usb_midi.h"

#if CFG_MIDI

void usb_midi_handle_packet(uint8_t slot_idx, const uint8_t *buf, uint8_t len) {
    (void)slot_idx;
    /* USB-MIDI transfers consist of 1..16 4-byte Event Packets: {cable|CIN, midi0, midi1, midi2} */
    for (uint8_t i = 0; (uint8_t)(i + 4U) <= len; i += 4U) {
        uint32_t pkt = ((uint32_t)buf[i]     << 24) |
                       ((uint32_t)buf[i + 1] << 16) |
                       ((uint32_t)buf[i + 2] << 8)  |
                       ((uint32_t)buf[i + 3]);
        if (pkt != 0U) {
            OUT_MIDI = pkt;
        }
    }
}

#endif /* CFG_MIDI */
