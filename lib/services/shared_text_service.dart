import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

typedef SharedText = ({String text, bool autoSearch});

class SharedTextService extends ChangeNotifier {
  static final instance = SharedTextService._();
  SharedTextService._();
  static const channel = MethodChannel('hadithsearcher/shared_text');
  SharedText? _pending;
  int _revision = 0;
  int get revision => _revision;

  Future<void> initialize() async {
    channel.setMethodCallHandler((call) async {
      if (call.method == 'sharedText') _receive(call.arguments);
    });
    try {
      final revision = _revision;
      final initialText = await channel.invokeMethod<Object>(
        'consumeSharedText',
      );
      if (revision == _revision) _receive(initialText);
    } on MissingPluginException {
      // Incoming Android text is unavailable on other platforms.
    }
  }

  void _receive(Object? message) {
    final incoming = switch (message) {
      // Older Android builds deliver editable shares as a plain string.
      String text => (text: text.trim(), autoSearch: false),
      {'text': String text, 'autoSearch': bool autoSearch} => (
        text: text.trim(),
        autoSearch: autoSearch,
      ),
      _ => null,
    };
    if (incoming == null || incoming.text.isEmpty) return;
    _pending = incoming;
    _revision++;
    notifyListeners();
  }

  void submitSearch(String text, {bool autoSearch = true}) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    _pending = (text: trimmed, autoSearch: autoSearch);
    _revision++;
    notifyListeners();
  }

  SharedText? takePendingText() {
    final text = _pending;
    _pending = null;
    return text;
  }
}
