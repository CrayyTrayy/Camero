# Camero 0.3

## Native cable mode

The Windows Forms client runs without Kestrel or a browser. It asks the local Apple service to open a USB tunnel to port 18765 and sends CMU2 followed by its 65-byte uncompressed P-256 public key. The phone responds with its ephemeral 65-byte public key. Derive a 32-byte master via HKDF-SHA256 over the ECDH shared secret, salt SHA256(PC public || phone public), info Camero2-USB. Display the first four bytes of HMAC-SHA256(master, Camero2-match) interpreted as a big-endian unsigned integer modulo 1000000 with leading zeroes. Compare both displays before accepting on iPhone. The phone waits for the encrypted PC hello before requesting approval. Reuse the trusted PC public key only in memory for the active session. The encrypted challenge and framing below apply with this master in place of the QR secret.

Native video uses NV12 or RGB24. Preview is independently downsampled to 640 × 360 at up to 10 fps. The driver registration is shared between the two modes.

## Optional web mode

PC shows UTF-8 JSON as QR. Version v=1, hosts is an array of private IPv4 addresses and secret is 32 random bytes in Base64. Credentials are in memory for this PC session. Treat QR images as credentials. Only scan codes from your own PC.

Wi-Fi uses TCP from phone to port 18764 on the PC. USB uses Apple usbmux ListDevices (USB only) and Connect on localhost 27015, tunneling the PC to the phone listener on 18765. USB replaces an authenticated Wi-Fi session. No Internet discovery, public STUN server or cloud account.

PC sends a 32-byte random challenge. Phone sends 32 independent random bytes. HKDF-SHA256 uses the QR secret as IKM, PC challenge followed by phone random as salt, UTF-8 Camero1-PC or Camero1-iOS as info according to sender. Each direction derives a separate 32-byte key. AES-256-GCM packets use a 12-byte nonce consisting of four zero bytes and the direction's monotonically increasing 64-bit big-endian counter starting at zero. Prefix is uint32 BE ciphertext plus tag length. The 16-byte tag follows ciphertext. Reject authentication errors and lengths over the configured limit. Close the connection before resetting any counter. This protocol has no independent security audit or forward secrecy if the QR secret leaks.

The first byte of authenticated plaintext is the type. 10 PC hello, 11 phone hello, 1 H.264 IDR with SPS and PPS first, 2 other H.264 access unit, 3 mono signed 16-bit little-endian PCM preceded by uint32 BE sample rate, 4 JSON Settings, 5 echoed opaque probe, 6 UTF-8 camera status. H.264 uses four-byte Annex B start codes. No B frames. Video is processed on arrival. Audio is scheduled independently in Web Audio. RTT includes queueing and does not indicate glass-to-glass latency.

Loopback UI at 127.0.0.1:18760 checks the session token and WebSocket Origin. The Windows service decodes H.264 using Media Foundation with D3D11 or CPU. The browser independently decodes preview frames using WebCodecs. Local image effects switch the camera to the slower browser canvas path. The DirectShow module advertises RGB24 via shared memory on the same PC. Like other virtual cameras it is intended for a trusted Windows user session.

