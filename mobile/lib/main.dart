import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:sing_box/sing_box.dart';
import 'package:ip_joker/proxy_link.dart';
import 'package:webview_flutter/webview_flutter.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const IpJokerApp());
}

class IpJokerApp extends StatelessWidget {
  const IpJokerApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'GOTHAM',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(useMaterial3: true, colorSchemeSeed: const Color(0xFFe53935)),
        home: const IpJokerHome(),
      );
}

class IpJokerHome extends StatefulWidget {
  const IpJokerHome({super.key});

  @override
  State<IpJokerHome> createState() => _IpJokerHomeState();
}

class _IpJokerHomeState extends State<IpJokerHome> {
  late final WebViewController controller;
  bool ready = false;
  bool nativeReady = false;
  Object? startupError;
  Future<void> _vpnQueue = Future<void>.value();

  @override
  void initState() {
    super.initState();
    controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel(
        'IPJokerNative',
        onMessageReceived: (message) => _handle(message.message),
      )
      ..addJavaScriptChannel(
        'GOTHAMDebug',
        onMessageReceived: (message) {
          debugPrint('GOTHAM JS: ${message.message}');
        },
      )
      ..setNavigationDelegate(NavigationDelegate(
        onPageStarted: (url) {
          debugPrint('GOTHAM WebView navigation started: $url');
        },
        onPageFinished: (url) {
          debugPrint('GOTHAM WebView finished: $url');
          if (mounted) setState(() => ready = true);
          _showStartupError();
        },
        onWebResourceError: (error) {
          debugPrint('GOTHAM WebView resource error: code=${error.errorCode} mainFrame=${error.isForMainFrame} url=${error.url} description=${error.description}');
        },
      ))
      ..loadFlutterAsset('assets/index.html');
    _initializeNative();
  }

  Future<void> _initializeNative() async {
    try {
      await SingBox.instance.initialize(const SingBoxOptions(
        logMaxLines: 300,
        android: SingBoxAndroidOptions(
          notificationTitle: 'GOTHAM',
          showTrafficInNotification: true,
          stopActionTitle: 'قطع اتصال GOTHAM',
        ),
      ));
      nativeReady = true;
      debugPrint('GOTHAM sing-box initialized successfully');
    } catch (error) {
      startupError = error;
      debugPrint('GOTHAM sing-box init failed: $error');
    }
    if (mounted) setState(() {});
    _showStartupError();
  }

  Future<void> _showStartupError() async {
    if (!ready || startupError == null) return;
    try {
      await controller.runJavaScript(
        'window.__ipjokerStartupError && window.__ipjokerStartupError(${jsonEncode(startupError.toString())});',
      );
    } catch (error) {
      debugPrint('GOTHAM could not display native startup error in WebView: $error');
    }
  }

  Future<void> _reply(String id, Map<String, dynamic> result) async {
    final idLiteral = jsonEncode(id);
    final resultLiteral = jsonEncode(jsonEncode(result));
    try {
      await controller.runJavaScript(
        'window.__ipjokerResolve && window.__ipjokerResolve($idLiteral, $resultLiteral);',
      );
    } catch (error) {
      debugPrint('GOTHAM reply failed: $error');
    }
  }

  Future<Map<String, dynamic>> _probeProxy(String host, int port, String type) async {
    final watch = Stopwatch()..start();
    final kind = type.toUpperCase();
    const targets = <List<String>>[
      ['www.cloudflare.com', '/cdn-cgi/trace'],
      ['www.gstatic.com', '/generate_204'],
    ];
    final failures = <String>[];

    try {
      if (kind == 'HTTP') {
        // Test multiple independent HTTPS destinations so one blocked judge
        // does not cause a working HTTP CONNECT proxy to be rejected.
        final authority = host.contains(':') ? '[$host]:$port' : '$host:$port';
        for (final target in targets) {
          final client = HttpClient()
            ..connectionTimeout = const Duration(seconds: 4)
            ..idleTimeout = const Duration(seconds: 2)
            ..userAgent = 'GOTHAM-Proxy-Check/2.0'
            ..findProxy = (_) => 'PROXY $authority';
          try {
            final request = await client
                .getUrl(Uri.parse('https://${target[0]}${target[1]}'))
                .timeout(const Duration(seconds: 5));
            request.followRedirects = false;
            final response = await request.close().timeout(const Duration(seconds: 5));
            final status = response.statusCode;
            await response.drain<void>().timeout(const Duration(seconds: 2));
            if (status == HttpStatus.ok || status == HttpStatus.noContent) {
              return {
                'ok': true,
                'status': status,
                'ms': watch.elapsedMilliseconds,
                'verified': 'https-connect',
                'target': target[0],
                'message': 'HTTP proxy CONNECT and HTTPS response succeeded via ${target[0]}',
              };
            }
            failures.add('${target[0]}: HTTP $status');
          } catch (error) {
            failures.add('${target[0]}: $error');
          } finally {
            client.close(force: true);
          }
        }
        throw HttpException('No HTTPS judge succeeded: ${failures.join(' | ')}');
      }

      if (kind == 'SOCKS5') {
        // Try more than one destination because public proxies may restrict hosts.
        for (final target in targets) {
          Socket? socket;
          try {
            socket = await Socket.connect(host, port, timeout: const Duration(seconds: 4));
            final reader = _SocketReader(socket);
            socket.add([0x05, 0x01, 0x00]);
            await socket.flush();
            final greeting = await reader.readExact(2).timeout(const Duration(seconds: 3));
            if (greeting[0] != 0x05 || greeting[1] != 0x00) {
              throw const FormatException('SOCKS5 no-auth negotiation failed');
            }
            final domain = utf8.encode(target[0]);
            socket.add([0x05, 0x01, 0x00, 0x03, domain.length, ...domain, 0x01, 0xBB]);
            await socket.flush();
            final head = await reader.readExact(4).timeout(const Duration(seconds: 4));
            if (head[0] != 0x05 || head[1] != 0x00) {
              throw FormatException('SOCKS5 CONNECT rejected (code ${head[1]})');
            }
            final atyp = head[3];
            final addrLen = atyp == 0x01
                ? 4
                : atyp == 0x04
                    ? 16
                    : atyp == 0x03
                        ? (await reader.readExact(1)).first
                        : -1;
            if (addrLen < 0) throw const FormatException('Invalid SOCKS5 address type');
            await reader.readExact(addrLen + 2).timeout(const Duration(seconds: 3));
            return {
              'ok': true,
              'status': 200,
              'ms': watch.elapsedMilliseconds,
              'verified': 'socks5-connect',
              'target': target[0],
              'message': 'SOCKS5 negotiation and remote CONNECT succeeded via ${target[0]}',
            };
          } catch (error) {
            failures.add('${target[0]}: $error');
          } finally {
            socket?.destroy();
          }
        }
        throw SocketException('No SOCKS5 destination CONNECT succeeded: ${failures.join(' | ')}');
      }

      if (kind == 'HTTPS') {
        // HTTPS means TLS to the proxy endpoint, then an HTTP CONNECT request.
        for (final target in targets) {
          Socket? socket;
          try {
            socket = await SecureSocket.connect(
              host,
              port,
              timeout: const Duration(seconds: 4),
              supportedProtocols: const ['http/1.1'],
            );
            final reader = _SocketReader(socket);
            socket.add(utf8.encode(
              'CONNECT ${target[0]}:443 HTTP/1.1\r\n'
              'Host: ${target[0]}:443\r\n'
              'User-Agent: GOTHAM-Proxy-Check/2.0\r\n'
              'Proxy-Connection: keep-alive\r\n\r\n',
            ));
            await socket.flush();
            final header = utf8.decode(
              await reader.readHeader().timeout(const Duration(seconds: 5)),
              allowMalformed: true,
            );
            final firstLine = header.split('\r\n').first;
            if (RegExp(r'^HTTP/1\.[01] 200(?: |$)').hasMatch(firstLine)) {
              return {
                'ok': true,
                'status': 200,
                'ms': watch.elapsedMilliseconds,
                'verified': 'https-proxy-connect',
                'target': target[0],
                'message': 'TLS to HTTPS proxy and CONNECT succeeded via ${target[0]}',
              };
            }
            failures.add('${target[0]}: $firstLine');
          } catch (error) {
            failures.add('${target[0]}: $error');
          } finally {
            socket?.destroy();
          }
        }
        throw SocketException('No HTTPS-proxy CONNECT succeeded: ${failures.join(' | ')}');
      }

      throw FormatException('Unsupported proxy type: $type');
    } catch (error) {
      return {
        'ok': false,
        'ms': watch.elapsedMilliseconds,
        'message': error.toString(),
        'failures': failures.take(3).toList(),
      };
    }
  }

  Future<String?> _verifyTunnelExitIp() async {
    const endpoints = [
      'https://api.ipify.org?format=json',
      'https://www.cloudflare.com/cdn-cgi/trace',
      'https://checkip.amazonaws.com',
      'https://icanhazip.com',
    ];
    for (final url in endpoints) {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 6)
        ..idleTimeout = const Duration(seconds: 2)
        ..userAgent = 'GOTHAM-Tunnel-Check/2.0';
      client.findProxy = (_) => 'DIRECT';
      try {
        final request = await client.getUrl(Uri.parse(url)).timeout(const Duration(seconds: 7));
        final response = await request.close().timeout(const Duration(seconds: 8));
        if (response.statusCode != HttpStatus.ok) {
          await response.drain<void>();
          continue;
        }
        final body = await response
            .transform(utf8.decoder)
            .join()
            .timeout(const Duration(seconds: 5));
        String? candidate;
        if (url.contains('ipify')) {
          final decoded = jsonDecode(body) as Map<String, dynamic>;
          candidate = decoded['ip']?.toString();
        } else if (url.contains('cloudflare')) {
          candidate = RegExp(r'^ip=(.+)$', multiLine: true).firstMatch(body)?.group(1)?.trim();
        } else {
          candidate = body.trim();
        }
        if (candidate != null && InternetAddress.tryParse(candidate) != null) return candidate;
      } catch (error) {
        debugPrint('GOTHAM tunnel egress check failed for $url: $error');
      } finally {
        client.close(force: true);
      }
    }
    return null;
  }

  Future<Map<String, dynamic>> _runSpeedTest() async {
    if (!SingBox.instance.status.isActive) {
      return {'ok': false, 'message': 'ابتدا VPN را وصل کن'};
    }
    final result = await SingBox.instance.testSpeed().timeout(const Duration(minutes: 2));
    return {
      'ok': true,
      'downloadMbps': result.downloadMbps,
      'uploadMbps': result.uploadMbps,
      'message': 'تست سرعت از داخل موتور sing-box تمام شد',
    };
  }

  Future<Map<String, dynamic>> _fetchText(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      throw const FormatException('آدرس منبع معتبر نیست');
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 6)
      ..idleTimeout = const Duration(seconds: 3)
      ..userAgent = 'GOTHAM/1.0';
    try {
      final request = await client.getUrl(uri).timeout(const Duration(seconds: 8));
      request.followRedirects = true;
      final response = await request.close().timeout(const Duration(seconds: 10));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        await response.drain<void>();
        return {'ok': false, 'status': response.statusCode, 'text': ''};
      }
      if (response.contentLength > 2 * 1024 * 1024) {
        await response.drain<void>();
        return {'ok': false, 'status': response.statusCode, 'text': '', 'message': 'فایل منبع بیش از حد بزرگ است'};
      }
      final bytes = BytesBuilder(copy: false);
      var total = 0;
      await for (final chunk in response.timeout(const Duration(seconds: 8))) {
        total += chunk.length;
        if (total > 2 * 1024 * 1024) {
          throw const FormatException('فایل منبع بیش از ۲ مگابایت است');
        }
        bytes.add(chunk);
      }
      return {
        'ok': true,
        'status': response.statusCode,
        'text': utf8.decode(bytes.takeBytes()),
      };
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _handle(String raw) async {
    var id = '0';
    var action = 'unknown';
    var stage = 'decode-request';
    try {
      final data = jsonDecode(raw) as Map<String, dynamic>;
      id = data['id']?.toString() ?? '0';
      action = data['action'] as String? ?? '';
      stage = 'dispatch-$action';
      final args = (data['args'] as Map?)?.cast<String, dynamic>() ?? {};

      switch (action) {
        case 'fetchText':
          final result = await _fetchText((args['url'] ?? '').toString());
          await _reply(id, result);
          break;

        case 'probeProxy':
          final host = (args['host'] ?? '').toString().trim();
          final port = int.tryParse((args['port'] ?? '').toString()) ?? 0;
          final type = (args['type'] ?? 'HTTP').toString().toUpperCase();
          if (!const ['HTTP', 'HTTPS', 'SOCKS5'].contains(type)) {
            await _reply(id, {'ok': false, 'message': 'نوع پروکسی پشتیبانی نمی‌شود'});
          } else if (host.isEmpty || port < 1 || port > 65535) {
            await _reply(id, {'ok': false, 'message': 'IP یا پورت نامعتبر است'});
          } else {
            await _reply(id, await _probeProxy(host, port, type));
          }
          break;

        case 'connect':
          stage = 'validate-proxy';
          final host = (args['host'] ?? '').toString();
          final port = int.tryParse((args['port'] ?? '').toString()) ?? 0;
          final type = (args['type'] ?? 'HTTP').toString();
          if (!nativeReady) {
            await _reply(id, {'ok': false, 'connected': false, 'message': 'موتور VPN آماده نیست؛ برنامه را یک‌بار ببند و باز کن'});
            break;
          }
          final proxyLink = buildProxyLink(host: host, port: port, type: type);
          stage = 'request-vpn-permission';
          await SingBox.instance.requestNotificationPermission();
          stage = 'start-sing-box';
          await _serializeVpn(() async {
            if (SingBox.instance.status.isActive) {
              await SingBox.instance.switchServer(proxyLink);
            } else {
              await SingBox.instance.connect(proxyLink);
            }
          });
          stage = 'read-vpn-status';
          final active = SingBox.instance.status.isActive;
          stage = 'verify-exit-ip';
          final exitIp = active ? await _verifyTunnelExitIp() : null;
          int? proxyPingMs;
          if (active) {
            try {
              final ping = await SingBox.instance
                  .pingCurrentServer()
                  .timeout(const Duration(seconds: 15));
              if (ping.success) proxyPingMs = ping.ping;
            } catch (error) {
              debugPrint('GOTHAM tunnel ping failed: $error');
            }
          }
          await _reply(id, {
            'ok': active && exitIp != null,
            'stage': active ? 'verify-exit-ip' : 'read-vpn-status',
            'connected': active,
            'internetOk': exitIp != null,
            'exitIp': exitIp,
            'proxyPingMs': proxyPingMs,
            'message': !active
                ? 'موتور VPN فعال نشد؛ وضعیت اتصال ناموفق است'
                : exitIp != null
                    ? 'VPN وصل شد · IP خروجی: $exitIp · تأخیر تونل: ${proxyPingMs == null ? 'نامشخص' : '$proxyPingMs ms'}'
                    : 'تونل VPN فعال است، اما دریافت IP خروجی تأیید نشد؛ ممکن است پراکسی اینترنت ندهد',
          });
          break;

        case 'disconnect':
          await _serializeVpn(() => SingBox.instance.disconnect());
          await _reply(id, {
            'ok': true,
            'connected': false,
            'message': 'اتصال VPN قطع شد',
          });
          break;

        case 'status':
          final status = SingBox.instance.status;
          await _reply(id, {
            'ok': true,
            'connected': status.isActive,
            'message': status.name,
          });
          break;
        case 'diagnostics':
          final status = SingBox.instance.status;
          await _reply(id, {
            'ok': true,
            'nativeReady': nativeReady,
            'connected': status.isActive,
            'vpnStatus': status.name,
            'startupError': startupError?.toString(),
          });
          break;


        case 'speedTest':
          await _reply(id, await _runSpeedTest());
          break;

        case 'save':
          await _reply(id, {'ok': true, 'message': 'پروفایل در حافظهٔ برنامه ذخیره شد'});
          break;

        default:
          await _reply(id, {'ok': false, 'message': 'درخواست ناشناخته است'});
      }
    } on SingBoxException catch (error, stackTrace) {
      debugPrint('GOTHAM action=$action stage=$stage sing-box error: ${error.message}\\n$stackTrace');
      await _reply(id, {'ok': false, 'action': action, 'stage': stage, 'errorType': 'SingBoxException', 'message': error.message, 'stack': stackTrace.toString().split('\\n').take(12).join('\\n')});
    } catch (error, stackTrace) {
      debugPrint('GOTHAM action=$action stage=$stage error: $error\\n$stackTrace');
      await _reply(id, {'ok': false, 'action': action, 'stage': stage, 'errorType': error.runtimeType.toString(), 'message': error.toString(), 'stack': stackTrace.toString().split('\\n').take(12).join('\\n')});
    }
  }

  Future<void> _serializeVpn(Future<void> Function() operation) {
    final next = _vpnQueue.then((_) => operation());
    _vpnQueue = next.catchError((Object _) {});
    return next;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: Stack(
            children: [
              WebViewWidget(controller: controller),
              if (!ready || !nativeReady && startupError == null)
                const Center(child: CircularProgressIndicator()),
            ],
          ),
        ),
      );
}

class _SocketReader {
  _SocketReader(Socket socket) : _iterator = StreamIterator<List<int>>(socket);
  final StreamIterator<List<int>> _iterator;
  final List<int> _buffer = [];
  Future<List<int>> readExact(int count) async {
    while (_buffer.length < count) {
      if (!await _iterator.moveNext()) throw const SocketException('Proxy closed the connection unexpectedly');
      _buffer.addAll(_iterator.current);
    }
    final result = _buffer.sublist(0, count);
    _buffer.removeRange(0, count);
    return result;
  }
  Future<List<int>> readHeader() async {
    while (true) {
      for (var i = 0; i <= _buffer.length - 4; i++) {
        if (_buffer[i] == 13 && _buffer[i+1] == 10 && _buffer[i+2] == 13 && _buffer[i+3] == 10) {
          final result = _buffer.sublist(0, i+4);
          _buffer.removeRange(0, i+4);
          return result;
        }
      }
      if (_buffer.length > 16384) throw const FormatException('Proxy response headers exceed 16 KiB');
      if (!await _iterator.moveNext()) throw const SocketException('Proxy closed before response headers completed');
      _buffer.addAll(_iterator.current);
    }
  }
}
