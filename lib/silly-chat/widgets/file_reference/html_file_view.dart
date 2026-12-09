import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

import '../../repositories/workspace_repository.dart';
import '../../storage/html_preview_server.dart';
import '../../storage/json_file_store.dart';

/// Windows 环境按应用作用域共享，避免多页面争用同一 WebView2 数据目录。
/// 仅首次进入 HTML 预览时初始化，独立于旧版入口。
final htmlWebViewEnvironmentProvider = FutureProvider<WebViewEnvironment?>((
  ref,
) async {
  if (!Platform.isWindows) return null;
  if (await WebViewEnvironment.getAvailableVersion() == null) {
    throw const FormatException('未找到 WebView2 运行环境，仍可返回编辑 HTML 源码');
  }
  final cache = await ref.watch(cacheDirectoryProvider.future);
  final directory = Directory(p.join(cache.path, 'html_webview'));
  await directory.create(recursive: true);
  final environment = await WebViewEnvironment.create(
    settings: WebViewEnvironmentSettings(userDataFolder: directory.path),
  );
  if (!ref.mounted) {
    await environment.dispose();
    return null;
  }
  ref.onDispose(() => unawaited(environment.dispose()));
  return environment;
});

class HtmlFileView extends ConsumerStatefulWidget {
  const HtmlFileView({super.key, required this.html, this.workspacePath});
  final String html;
  final String? workspacePath;

  @override
  ConsumerState<HtmlFileView> createState() => _HtmlFileViewState();
}

class _HtmlFileViewState extends ConsumerState<HtmlFileView> {
  HtmlPreviewServer? _server;
  InAppWebViewController? _controller;
  String? _error;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      await ref.read(htmlWebViewEnvironmentProvider.future);
      if (!mounted) return;
      final repository =
          widget.workspacePath == null
              ? null
              : await ref.read(workspaceRepositoryProvider.future);
      if (!mounted) return;
      final server = await HtmlPreviewServer.start(
        html: widget.html,
        workspacePath: widget.workspacePath,
        repository: repository,
      );
      if (!mounted) {
        await server.close();
      } else {
        setState(() => _server = server);
      }
    } catch (error) {
      if (mounted) setState(() => _error = 'HTML 预览启动失败：$error');
    }
  }

  @override
  void didUpdateWidget(covariant HtmlFileView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.html != widget.html && _server != null) {
      _server!.html = widget.html;
      unawaited(_controller?.reload());
    }
  }

  @override
  void dispose() {
    final server = _server;
    if (server != null) unawaited(server.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final environment = ref.watch(htmlWebViewEnvironmentProvider);
    if (_error != null || environment.hasError) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(_error ?? 'HTML 预览不可用：${environment.error}'),
        ),
      );
    }
    final server = _server;
    if (server == null || environment.isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    return InAppWebView(
      webViewEnvironment: environment.asData?.value,
      initialUrlRequest: URLRequest(url: WebUri.uri(server.uri)),
      initialSettings: InAppWebViewSettings(
        useShouldOverrideUrlLoading: true,
        allowFileAccess: false,
        allowContentAccess: false,
        allowFileAccessFromFileURLs: false,
        allowUniversalAccessFromFileURLs: false,
        javaScriptCanOpenWindowsAutomatically: false,
      ),
      onWebViewCreated: (controller) => _controller = controller,
      shouldOverrideUrlLoading: (controller, action) async {
        final target = action.request.url;
        if (target != null && server.contains(target))
          return NavigationActionPolicy.ALLOW;
        if (target != null &&
            action.isForMainFrame &&
            action.hasGesture == true &&
            (target.scheme == 'https' || target.scheme == 'http')) {
          await launchUrl(target, mode: LaunchMode.externalApplication);
        }
        return NavigationActionPolicy.CANCEL;
      },
      onReceivedError: (controller, request, error) {
        if (request.isForMainFrame == true && mounted) {
          setState(() => _error = 'HTML 加载失败：${error.description}');
        }
      },
    );
  }
}
