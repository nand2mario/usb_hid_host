/* usb_midi.h : USB Audio/MIDIStreaming class driver (0x01/0x03) */
#ifndef USB_HOST_MINI_MIDI_H
#define USB_HOST_MINI_MIDI_H

#include "usb_core.h"

void usb_midi_handle_packet(uint8_t slot_idx, const uint8_t *buf, uint8_t len);

#endif /* USB_HOST_MINI_MIDI_H */
