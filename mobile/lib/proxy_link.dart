import 'dart:io';

String buildProxyLink({
  required String host,
  required int port,
  required String type,
}) {
  final normalizedHost = host.trim();
  final normalizedType = type.trim().toUpperCase();

  if (normalizedHost.isEmpty ||
      port < 1 ||
      port > 65535 ||
      !{'HTTP', 'HTTPS', 'SOCKS5'}.contains(normalizedType)) {
    throw const FormatException('Invalid proxy address, type, or port');
  }

  // Reject URL fragments, credentials, paths and other input that could
  // silently change the endpoint parsed by sing-box.
  if (RegExp(r'[\s/@?#%\\]').hasMatch(normalizedHost)) {
    throw const FormatException('Proxy host must be a hostname or IP address');
  }

  var unwrappedHost = normalizedHost;
  final startsBracket = normalizedHost.startsWith('[');
  final endsBracket = normalizedHost.endsWith(']');
  if (startsBracket != endsBracket) {
    throw const FormatException('Invalid bracketed IPv6 address');
  }
  if (startsBracket && endsBracket) {
    unwrappedHost = normalizedHost.substring(1, normalizedHost.length - 1);
  }
  if (unwrappedHost.isEmpty) {
    throw const FormatException('Proxy host is empty');
  }

  final isIpv6 = unwrappedHost.contains(':');
  if (isIpv6) {
    final parsed = InternetAddress.tryParse(unwrappedHost);
    if (parsed == null || parsed.type != InternetAddressType.IPv6) {
      throw const FormatException('Invalid IPv6 address');
    }
  } else {
    if (unwrappedHost.length > 253 ||
        unwrappedHost.startsWith('.') ||
        unwrappedHost.endsWith('.')) {
      throw const FormatException('Invalid hostname');
    }
    final labels = unwrappedHost.split('.');
    final labelPattern = RegExp(r'^[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?$');
    if (labels.any((label) => label.isEmpty || !labelPattern.hasMatch(label))) {
      throw const FormatException('Invalid hostname');
    }
    if (RegExp(r'^\d+(?:\.\d+){3}$').hasMatch(unwrappedHost)) {
      final parsed = InternetAddress.tryParse(unwrappedHost);
      if (parsed == null || parsed.type != InternetAddressType.IPv4) {
        throw const FormatException('Invalid IPv4 address');
      }
    }
  }

  final safeHost = isIpv6 ? '[$unwrappedHost]' : unwrappedHost;
  final scheme = switch (normalizedType) {
    'SOCKS5' => 'socks5',
    'HTTPS' => 'https',
    _ => 'http',
  };
  final link = '$scheme://$safeHost:$port';
  final parsed = Uri.tryParse(link);
  if (parsed == null ||
      parsed.host.isEmpty ||
      parsed.port != port ||
      parsed.userInfo.isNotEmpty ||
      parsed.path.isNotEmpty ||
      parsed.query.isNotEmpty ||
      parsed.fragment.isNotEmpty) {
    throw const FormatException('Invalid proxy address');
  }
  return link;
}
