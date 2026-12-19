import 'dart:js_interop';

@JS('flashdropVoiceSearch')
external JSPromise<JSString> _listen();
Future<String> listenForSearch() async => (await _listen().toDart).toDart;
