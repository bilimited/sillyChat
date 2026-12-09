import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';
abstract class BaseController extends GetxController {
  Completer<void> _readyCompleter = Completer<void>();
  Future<void> get ready => _readyCompleter.future;
  @override
  void onInit() {
    super.onInit();
  }
  @protected
  void markReady() {
    if (!_readyCompleter.isCompleted) {
      _readyCompleter.complete();
    }
  }

  void markNotReady() {
    if (_readyCompleter.isCompleted) {
      _readyCompleter = Completer<void>();
    }
  }
}