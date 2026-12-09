import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_background/flutter_background.dart';
import 'package:flutter_example/chat-app/constants.dart';
import 'package:flutter_example/chat-app/main_page.dart';
import 'package:flutter_example/chat-app/mobile_main_page.dart';
import 'package:flutter_example/chat-app/pages/other/on_boarding_page.dart';
import 'package:flutter_example/chat-app/providers/base_controller.dart';
import 'package:flutter_example/chat-app/providers/character_controller.dart';
import 'package:flutter_example/chat-app/providers/chat_controller.dart';
import 'package:flutter_example/chat-app/providers/chat_option_controller.dart';
import 'package:flutter_example/chat-app/providers/chat_session_controller.dart';
import 'package:flutter_example/chat-app/providers/log_controller.dart';
import 'package:flutter_example/chat-app/providers/lorebook_controller.dart';
import 'package:flutter_example/chat-app/providers/prompt_controller.dart';
import 'package:flutter_example/chat-app/providers/setting_controller.dart';
import 'package:flutter_example/chat-app/providers/story_controller.dart';
import 'package:flutter_example/chat-app/providers/vault_setting_controller.dart';
import 'package:flutter_example/chat-app/utils/built_in_tools.dart';
import 'package:flutter_example/chat-app/utils/init_app.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart'
    hide AndroidResource;
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:get/get.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'silly-chat/main.dart' as next;

final localhostServer = InAppLocalhostServer(documentRoot: 'assets');
WebViewEnvironment? webViewEnvironment;

void main() => next.main();

Future<void> runLegacyApp() async {
  WidgetsFlutterBinding.ensureInitialized();

  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
    final availableVersion = await WebViewEnvironment.getAvailableVersion();

    assert(availableVersion != null,
        'Failed to find an installed WebView2 runtime or non-stable Microsoft Edge installation.');

    webViewEnvironment = await WebViewEnvironment.create(
        settings: WebViewEnvironmentSettings(userDataFolder: 'custom_path'));
  }

  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    await InAppWebViewController.setWebContentsDebuggingEnabled(kDebugMode);
  }

  await SettingController.loadVaultName();
  SillyChatApp.packageInfo = await PackageInfo.fromPlatform();
  runApp(SillyChatApp());
  //await SettingController.loadInitialData();

  if (Platform.isAndroid) {
    initBackgroundService();
  }

  PlatformDispatcher.instance.onError = (err, stack) {
    LogController.log("Dart错误:$err ", LogLevel.error);
    Get.snackbar('Dart错误', '$err');

    return false;
  };
  // 显示加载界面
  await SillyChatApp.waitAllReadyAndNotify();
}

Future<void> initBackgroundService() async {
  final androidConfig = FlutterBackgroundAndroidConfig(
    notificationTitle: "Silly Chat",
    notificationText: "少女祈祷中...",
    notificationImportance: AndroidNotificationImportance.normal,
    notificationIcon: AndroidResource(
        name: 'avatar.png', defType: 'drawable'), // 需要在 res/drawable 添加图标
  );
  await FlutterBackground.initialize(androidConfig: androidConfig);
}

class SillyChatApp extends StatelessWidget {
  final defalutThemeDay = ThemeData(
    colorScheme: ColorScheme.fromSeed(seedColor: Colors.blue),
    useMaterial3: true,
    fontFamily: Platform.isWindows ? "思源黑体" : null,
  );
  final defaultThemeNight = ThemeData(
    colorScheme: ColorScheme.fromSeed(
        seedColor: const Color.fromARGB(255, 135, 191, 237),
        brightness: Brightness.dark),
    useMaterial3: true,
    fontFamily: Platform.isWindows ? "思源黑体" : null,
  );

  static late PackageInfo packageInfo;

  static RxBool isAppLoading = true.obs;

  SillyChatApp({super.key});
  final SettingController setting = Get.put(SettingController());
  final VaultSettingController vaultSettings =
      Get.put(VaultSettingController());
  final PromptController prompts = Get.put(PromptController());
  final CharacterController characters = Get.put(CharacterController());
  final ChatController chats = Get.put(ChatController());
  final LogController logs = Get.put(LogController());
  final ChatOptionController chatOptions = Get.put(ChatOptionController());
  final LoreBookController loreBooks = Get.put(LoreBookController());
  final StoryController stories = Get.put(StoryController());

  static List<BaseController> getAllControllers() {
    return [
      Get.find<SettingController>(),
      Get.find<VaultSettingController>(),
      Get.find<PromptController>(),
      Get.find<CharacterController>(),
      Get.find<ChatController>(),
      Get.find<ChatOptionController>(),
      Get.find<LoreBookController>(),
      Get.find<StoryController>(),
    ];
  }


  static Future<void> waitAllReadyAndNotify() async {
    isAppLoading.value = true;
    try {
      getAllControllers().forEach((e) => e.markNotReady());
      await Future.wait(getAllControllers().map((e) => e.ready));
      // 所有 Controller 初始化完成后，在这里执行后续逻辑
      debugPrint("All controllers are ready");

      BuiltInTools.registerAll();

      if (VaultSettingController.of().isFirstOpen.value) {
        debugPrint("首次进入应用。。。");
        debugPrintStack();
        await InitApp.initData();
      }
      isAppLoading.value = false;
    } catch (e, s) {
      debugPrint("waitAllReadyAndNotify error: $e");
      debugPrint("$s");
    } finally {}
  }

  static Future<void> restart() async {
    SettingController.vaultPath = await SettingController.of.getVaultPath();

    isAppLoading.value = true;

    Get.find<CharacterController>().characters.value = [];
    await Get.find<CharacterController>().loadCharacters();
    Get.find<PromptController>().prompts.value = [];
    await Get.find<PromptController>().loadPrompts();

    Get.find<ChatController>().chats.value = [];
    ChatController.of.chatIndex.clear();
    ChatController.of.recentChats.clear();
    ChatController.of.currentPath.value = '';
    ChatController.of.currentChat.value = ChatSessionController.uninitialized();
    ChatController.of.loadRecentChats();
    if (ChatController.of.pageController.hasClients) {
      ChatController.of.pageController.animateToPage(0,
          duration: Durations.medium1, curve: Curves.easeInOut);
    }

    Get.find<VaultSettingController>().apis.value = [];
    await Get.find<VaultSettingController>().loadSettings();
    Get.find<ChatOptionController>().chatOptions.value = [];
    await Get.find<ChatOptionController>().loadChatOptions();
    Get.find<LoreBookController>().lorebooks.value = [];
    await Get.find<LoreBookController>().loadLorebooks();

    Get.find<StoryController>().stories.value = [];
    await Get.find<StoryController>().loadStories();

          if (VaultSettingController.of().isFirstOpen.value) {
        debugPrint("首次进入应用。。。");
        debugPrintStack();
        await InitApp.initData();
      }
      isAppLoading.value = false;
  }

  static String getVersion() {
    return "v${packageInfo.version}";
  }

  static void showChangelogDialog({
    required BuildContext context,
  }) {
    showDialog(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: Text('更新日志'),
          content: SizedBox(
            width: double.maxFinite, // 确保宽度撑满
            height: 400,
            child: SingleChildScrollView(
              child: Markdown(
                data: Constants.CHANGE_LOG,
                shrinkWrap: true,
                physics:
                    const NeverScrollableScrollPhysics(), // 禁用 Markdown 内部滚动，由外层 ScrollView 控制
                // 可选：自定义样式
                styleSheet: MarkdownStyleSheet(
                  p: TextStyle(fontSize: 14),
                  h1: const TextStyle(
                      fontSize: 20, fontWeight: FontWeight.bold),
                  h2: const TextStyle(
                      fontSize: 18, fontWeight: FontWeight.bold),
                  h3: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.bold),
                  // 其他样式可按需调整
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.of(dialogContext).pop();
              },
              child: const Text('关闭'),
            ),
          ],
        );
      },
    );
  }

  /// 用于显示单行提示消息。显示错误信息请使用Get.snackbar。
  static void snackbar(BuildContext context, String message,
      {Duration duration = const Duration(milliseconds: 1500),
      SnackBarAction? action}) {
    //BotToast.showSimpleNotification(title: message, duration: duration);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        duration: duration,
        action: action,
      ),
    );
  }

  static void snackbarErr(BuildContext context, String message,
      {Duration duration = const Duration(milliseconds: 1500)}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: Theme.of(context).colorScheme.error,
        content: Text(
          message,
          style: TextStyle(color: Theme.of(context).colorScheme.onError),
        ),
        behavior: SnackBarBehavior.floating,
        duration: duration,
      ),
    );
  }

  // 调试时可以在括号前面加!来切换成移动端模式，构建的时候记得切回去
  static bool isDesktop() {
    return false;
    if (kDebugMode) {
      return !(Platform.isWindows || Platform.isLinux || Platform.isMacOS);
    }
    return Platform.isWindows || Platform.isLinux || Platform.isMacOS;
  }

  @override
  Widget build(BuildContext context) {
    final vaultSettings = VaultSettingController.of();
    final setting = SettingController.of;
    return Obx(() => GetMaterialApp(
          title: 'Silly Chat',
          theme: vaultSettings.themeLight.value,
          darkTheme: vaultSettings.themeNight.value,
          themeMode:
              setting.isDarkMode.value ? ThemeMode.dark : ThemeMode.light,
          builder: (context, child) {
            return MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(0.95)),
                child: child!);
          },
          home: isAppLoading.value
              ? Scaffold(
                  body: SizedBox.shrink(),
                )
              : vaultSettings.isShowOnBoardPage.value
                  ? OnBoardingPage()
                  : isDesktop()
                      ? const MainPage()
                      : const MainPageMobile(),
        ));
  }
}
