import 'dart:convert';
import 'dart:js_interop';

@JS('flashdropRazorpayCheckout')
external JSPromise<JSString> _openCheckout(JSString options);

Future<Map<String, dynamic>> openRazorpayTestCheckout(
  Map<String, dynamic> options,
) async {
  final response = await _openCheckout(jsonEncode(options).toJS).toDart;
  return Map<String, dynamic>.from(jsonDecode(response.toDart) as Map);
}
