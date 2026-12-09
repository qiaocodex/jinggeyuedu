import 'dart:async';

/// 把底层网络异常翻译成用户能看懂、能采取行动的中文提示。
/// 网络类问题（DNS 被拦截、连接被重置等）与解析类问题需要区分开，
/// 否则用户会把"站点不可达"误当成"书源规则不对"。
String friendlyNetworkError(Object error) {
  if (error is TimeoutException) {
    return '请求超时，站点可能被当前网络屏蔽或响应过慢（可切换网络/开启代理后重试）';
  }
  final text = error.toString();
  if (text.contains('Failed host lookup') ||
      text.contains('nodename nor servname') ||
      text.contains('Name or service not known')) {
    return '域名解析失败，当前网络可能屏蔽了该站点（可切换网络、修改 DNS 或开启代理）';
  }
  if (text.contains('Connection reset') ||
      text.contains('Connection refused') ||
      text.contains('Connection closed')) {
    return '连接被重置，站点可能被当前网络屏蔽';
  }
  if (text.contains('HandshakeException') ||
      text.contains('CERTIFICATE_VERIFY_FAILED')) {
    return 'HTTPS 证书校验失败，站点证书可能已过期或被中间网络劫持';
  }
  if (text.contains('SocketException') || text.contains('ClientException')) {
    return '网络连接失败，请检查网络后重试';
  }
  return text.length > 110 ? '${text.substring(0, 110)}…' : text;
}
