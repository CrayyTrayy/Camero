# Camero 0.4

## Native transport

The Windows Forms client runs without Kestrel or a browser. It asks the local Apple service to open a USB tunnel to port 18765 and sends CMU2 followed by its 65-byte uncompressed P-256 public key. The phone responds with its ephemeral 65-byte public key. Derive a 32-byte master via HKDF-SHA256 over the ECDH shared secret, salt SHA256(PC public || phone public), info Camero2-USB. Display the first four bytes of HMAC-SHA256(master, Camero2-match) interpreted as a big-endian unsigned integer modulo 1000000 with leading zeroes. Compare both displays before accepting on iPhone. The phone waits for the encrypted PC hello before requesting approval. Reuse the trusted PC public key only in memory for the active session. The encrypted challenge and framing below apply with this master in place of the QR secret.

Native video uses NV12 or RGB24. Preview is independently downsampled to 640 × 360 at up to 10 fps. The driver registration is shared between the two modes.

## Local network

In Auto and Wi-Fi modes the iPhone advertises _camero4._tcp.local over Bonjour and listens on TCP 18766 on Wi-Fi. The desktop uses legacy unicast reply mDNS PTR queries and connects to the responder on its local IPv4 subnet. Manual address selection skips discovery. Discovery results are untrusted until both parties verify the pairing. Both paths use the same P-256 session mechanism. The HKDF label Camero2-USB is retained for compatibility on both paths.

The PC sends 32 random bytes followed by a 32-byte random response from the phone. HKDF-SHA256 uses the ECDH-derived master key as IKM and the concatenated random values as salt. UTF-8 info labels Camero1-PC and Camero1-iOS derive separate directional keys. AES-256-GCM uses a 12-byte nonce consisting of 4 zero bytes and a 64-bit big-endian counter starting at 0 per direction. Network frames have a 32-bit big-endian length, ciphertext and 16-byte tag. Encrypted payload types are 10/11 for mutual hello, 1/2 for key and delta H.264 Annex B frames, 3 for mono PCM, 4 for control JSON, 5 for RTT probe and 6 for device status. The protocol has not been independently audited.

In Auto the PC polls Apple USB devices while Wi-Fi is active. A successfully authenticated USB session displaces Wi-Fi. When USB closes, Wi-Fi discovery resumes. A user-selected USB mode never calls discovery; Wi-Fi mode never contacts Apple usbmux.

