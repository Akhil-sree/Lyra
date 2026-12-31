import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'lyra_error.dart';

/// Turns a transport failure into something the learner can act on, or null
/// when [e] is not one. Requests use whatever network Android has active,
/// including a VPN, so no message ever asks for a VPN to be switched off.
LyraException? networkError(Object e, {String host = 'OpenRouter'}) {
  if (e is TimeoutException) {
    return LyraException(LyraErrorCode.openRouterTimeout,
        '$host took too long to answer. Try again.');
  }
  if (e is TlsException) {
    return LyraException(LyraErrorCode.noInternet,
        'No secure connection to $host. If this Wi-Fi has a sign-in page, sign in first. Also check the phone\'s date and time.');
  }
  if (e is SocketException || e is http.ClientException) {
    final text = '$e'.toLowerCase();
    if (text.contains('failed host lookup')) {
      return LyraException(LyraErrorCode.noInternet,
          'Internet connection unavailable, or this network cannot look up $host (DNS). Check Wi-Fi, mobile data or your Private DNS setting.');
    }
    if (text.contains('timed out')) {
      return LyraException(LyraErrorCode.openRouterTimeout,
          'The connection to $host timed out. The network may be slow. Try again.');
    }
    if (text.contains('connection refused') || text.contains('reset')) {
      return LyraException(LyraErrorCode.noInternet,
          'Internet connection problem: the network refused the connection to $host. Try again or use another network.');
    }
    return const LyraException(LyraErrorCode.noInternet,
        'Internet connection unavailable. Check Wi-Fi or mobile data.');
  }
  return null;
}
