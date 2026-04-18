# 🎮 RadioLink T8FB BLE Transmitter Reader

Read live channel data from a RadioLink T8FB RC transmitter over Bluetooth Low Energy on macOS and in the browser.

![Screenshot](screenshot.png)

## 📡 BLE Protocol

The T8FB uses a SinoWealth BLE module with custom GATT services.

### GATT Overview

BLE devices expose data through GATT (Generic Attribute Profile) — a hierarchy of **services** (groups of related data) and **characteristics** (individual data endpoints that can be read, written, or subscribed to for notifications). The T8FB's BLE module (made by SinoWealth) defines several custom services for transmitting transmitter data and exchanging encryption keys.

### Services and Characteristics

| Service | Characteristic | Properties | Purpose |
|---------|---------------|------------|---------|
| `FFE0` | `FFE4` | Notify | All data from transmitter (config + live channels) |
| `FFE5` | `FFE9` | Write | Send commands to transmitter |
| `FFEA` | `FFEB` | Notify | Stream flow control |
| `FF90` | `FF9A` | Write, Notify | AES key exchange |

### Connection Sequence

The transmitter requires a timed initialization and AES key exchange before it sends live channel data. Without AES, only static configuration packets are transmitted.

1. Subscribe to `FFE4` notifications
2. Wait 300ms
3. Subscribe to `FFEB` notifications
4. Wait 300ms
5. Subscribe to `FF9A` notifications
6. Wait 500ms
7. Generate 8 random bytes, append a checksum byte (sum of bytes 0-7, truncated to uint8), write all 9 bytes to `FF9A`
8. Wait for `FF9A` notification — device responds with its own 9-byte key (same format: 8 key bytes + checksum)
9. Validate checksum, store the device's 8-byte key
10. All subsequent `FFE4` data must be decrypted using the device key

### AES Decryption

The protocol uses AES-128 in a CTR-like mode built on ECB:

**Base key** (16 bytes): ASCII `"1234567890123456"`

**IV block** (16 bytes): `[0x5A, 0x31, C3, C2, C1, C0, 0x36, K4, 0x38, K5, 0x30, K6, 0x32, K7, 0x00, B]`

Where:
- `K4..K7` = device key bytes 4-7 (shuffled into the IV)
- `C3..C0` = 32-bit big-endian packet counter (starts at 0, increments per packet)
- `B` = block index within packet (1-based)
- `0x5A` = direction marker (device-to-host)

**Key modification**: device key bytes 0-3 replace base key positions `[0], [5], [10], [15]`.

**Decryption**: AES-ECB encrypt the IV block using the modified key to produce a keystream. XOR the keystream with the ciphertext. For packets longer than 16 bytes, increment the block index and generate additional keystream.

### Packet Format

After decryption, live data packets have the format:

```
Byte 0: 0xFE (header)
Byte 1: packet type
Byte 2+: payload
```

| Type | Payload | Description |
|------|---------|-------------|
| `0x17` | 8 × 16-bit BE values | Raw stick positions (pre-mixing) |
| `0x18` | 8 × 16-bit BE values + 16-bit voltage | Processed channel output values |
| `0x19` | RSSI, Rx, telemetry fields | Telemetry data |

Channel values are 16-bit big-endian unsigned integers. Typical range is ~200-1800 with ~1000 as center.

### Configuration Packets (unencrypted)

Before AES is established, the transmitter continuously sends configuration dump packets:

```
Byte 0: 0xFE (header)
Byte 1: 0x0C (length)
Byte 2: config type (0x44, 0x55, 0x66, etc.)
Bytes 3-10: config data
Last byte: 0xFE (trailer)
```

These contain settings like channel reverse flags, subtrim, endpoints, and failsafe values. They do not reflect live stick positions.

## 🔨 Building (macOS native)

```
cd objc
make
./radiolink
```

Requires macOS with CoreBluetooth. The binary connects to the transmitter, performs the AES handshake, and prints 8 channel values to stdout, updating in place with `\r`.

## 🌐 Browser (Web Bluetooth)

Serve `index.html` over localhost:

```
npx serve .
```

Open in Chrome and click **Connect RadioLink T8FB**. The page connects via Web Bluetooth, performs the same AES handshake, and displays live channel values with bar graphs.

> Web Bluetooth requires Chrome. Safari and Firefox do not support it.

## 📄 License

Licensed under the [Apache License, Version 2.0](LICENSE).
