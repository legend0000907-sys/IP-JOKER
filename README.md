# GOTHAM

GOTHAM is a Persian RTL Android proxy finder and VPN client. The Android app is a Flutter shell with a bundled, standalone HTML interface and an embedded sing-box engine.

## What is included

- A single bundled HTML interface at `mobile/assets/index.html`; the same page is mirrored to `web/index.html`.
- Android VPN operation through the `sing_box` Flutter plugin and Android `VpnService`.
- Native connect / disconnect, current connection status, and a post-connect public egress-IP check.
- Native speed test through sing-box (download and upload).
- Public proxy discovery from country-specific ProxyScrape JSON shards for European countries. The scanner keeps public IPv4 HTTP and SOCKS5 records only and labels their source country.
- Native HTTP proxy validation with a real HTTPS request and destination certificate validation; SOCKS5 negotiation plus remote CONNECT; HTTPS-wrapped proxy TLS plus CONNECT.
- Bounded source downloads and endpoint input validation.

## Build the Android APK

A push to `main` that changes `mobile/**` starts the GitHub Actions build automatically. To start it manually:

1. Open the repository's **Actions** tab.
2. Select **Build GOTHAM Android APK**.
3. Choose **Run workflow**.
4. Download the `GOTHAM-Android-ARM64` artifact.
5. Install `GOTHAM-arm64-v8a.apk` on a 64-bit ARM Android device.

The APK uses application ID `com.ipjoker.app` to preserve the existing Android package identity. The minimum Android API level is 24 (Android 7.0).

## Important limitations and safety

- An HTML file opened in a normal browser cannot create an Android system VPN. The VPN function is available in the APK because it includes the native Android VPN service.
- A proxy appearing in a public list is not proof that it is currently reachable. A successful protocol handshake is not a guarantee of stable throughput or access to every website.
- The scanner's SOCKS5 check proves negotiation and remote CONNECT, not a complete TLS transfer or speed benchmark. The APK's post-connect IP check determines whether its own HTTPS request traversed the VPN. The speed test is a separate measurement.
- Public proxies are operated by unknown parties. An HTTP proxy connection is not encrypted between the phone and proxy; HTTPS destinations are still certificate-validated through the tunnel, but the proxy can see connection metadata. An HTTPS-wrapped proxy encrypts the phone-to-proxy leg. A low reputation-risk score does not prove that the operator is trustworthy, that traffic is not logged, or that a proxy is safe. Do not use public proxies for banking, passwords, private messages, or sensitive accounts.
- The current endpoint form supports unauthenticated HTTP, HTTPS-wrapped HTTP, and SOCKS5 endpoints. Username/password proxy authentication is not implemented yet.
- GitHub Actions creates a test APK signed with the Android debug signing configuration. This is suitable for testing, not Play Store distribution or a production signing identity. Replacing an already-installed build signed with a different temporary key may require uninstalling that build first.

## Licensing

The `sing_box` plugin and bundled sing-box core are GPL-3.0-or-later. Keep the required license notices and provide the corresponding source when redistributing the app. The Flutter plugin is community-maintained and is not an official SagerNet product.
