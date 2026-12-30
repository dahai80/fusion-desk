import '../auth/native_auth_models.dart';

/// UI locale for the shared controller experience.
enum UiLocale { en, zh }

/// Look-up strings for the controller UI. English and Simplified Chinese are
/// the two supported languages; every user-facing label resolves through
/// this class so widgets stay locale-free.
final class UiStrings {
    UiStrings(this.locale);

    final UiLocale locale;

    bool get isZh => locale == UiLocale.zh;

    String _pick(String en, String zh) => isZh ? zh : en;

    String get appTitle => _pick('Fusion Desk', 'Fusion 远程桌面');
    String get loginTitle => _pick('Sign in', '登录');
    String get passwordLabel => _pick('Access password', '访问密码');
    String get rememberPassword => _pick('Remember password', '记住密码');
    String get passwordStoreError => _pick(
        'Could not update the saved password. Check device storage.',
        '无法更新已保存的密码，请检查设备的安全存储。',
    );
    String get loginButton => _pick('Sign in', '登录');
    String loginError(AuthFailureCategory category) => switch (category) {
        AuthFailureCategory.credentials => _pick(
            'Sign-in rejected. Check the access password and controller address.',
            '控制器拒绝登录，请检查访问密码和控制器地址。',
        ),
        AuthFailureCategory.network => _pick(
            'Could not reach the controller. Check the network and try again.',
            '无法连接控制器，请检查网络后重试。',
        ),
        AuthFailureCategory.tls => _pick(
            'Secure connection failed. Check the controller address and certificate.',
            '安全连接失败，请核对控制器地址和证书。',
        ),
        AuthFailureCategory.storage => _pick(
            'Could not save the session. Check secure storage on this device.',
            '无法保存登录会话，请检查设备的安全存储。',
        ),
        AuthFailureCategory.expired => _pick(
            'Session already expired. Check the clocks on both devices.',
            '登录会话已过期，请检查两台设备的时间。',
        ),
        AuthFailureCategory.protocolVersion || AuthFailureCategory.protocol => _pick(
            'Unexpected response. Check the controller address and app version.',
            '控制器响应异常，请核对控制器地址和应用版本。',
        ),
    };
    String get expiredTitle => _pick('Session expired', '会话已过期');
    String get expiredBody => _pick(
        'Your controller session expired. Sign in again to continue.',
        '控制会话已过期，请重新登录。',
    );
    String get endpointLabel => _pick('Controller', '控制器');
    String get trustLabel => _pick(
        'Certificate pinned on first enrollment',
        '证书已在注册时锁定',
    );
    String get connectTitle => _pick('Connect to a host', '连接主机');
    String get codeLabel => _pick('Session code', '会话代码');
    String get connectButton => _pick('Connect', '连接');
    String get connecting => _pick('Connecting…', '连接中…');
    String get pairingTitle => _pick('Pairing required', '需要配对');
    String get pairingPrompt => _pick(
        'Enter the pairing code shown on the host.',
        '请输入主机上显示的配对码。',
    );
    String get pairingSubmit => _pick('Pair', '配对');
    String get hostKeyChangedTitle => _pick('Host key changed', '主机密钥已变更');
    String get hostKeyChangedBody => _pick(
        'The host identity does not match the pinned key. Recovery forgets '
            'the stored key; only continue if you re-trusted this Mac.',
        '主机身份与已锁定密钥不一致。恢复操作将清除存储密钥；'
            '仅在确认重新信任此 Mac 后继续。',
    );
    String get hostKeyRecoverButton => _pick('Forget key and reconnect', '清除密钥并重连');
    String get failedTitle => _pick('Connection failed', '连接失败');
    String get retry => _pick('Retry', '重试');
    String get backToLogin => _pick('Sign in again', '重新登录');
    String get noScreenPackets => _pick(
        'No screen video from the Mac. Check that its display is awake.',
        '还没收到 Mac 的画面。请确认显示器已唤醒。',
    );
    String get noScreenPicture => _pick(
        'Video arrived, but the iPhone could not display it.',
        '已收到视频，但 iPhone 还没显示出画面。',
    );
    String get waitingForVideo => _pick('Connected. Waiting for video…', '已连接，正在等待远程画面…');
    String get waitingForHost => _pick('Waiting for the host…', '等待主机…');
    String get safetyCodeLabel => _pick('Safety code', '安全码');
    String get wheelMode => _pick('Scroll wheel', '滚轮');
    String get wheelUp => _pick('Scroll up', '向上滚动');
    String get wheelDown => _pick('Scroll down', '向下滚动');
    String get wheelDrag => _pick('Drag to scroll, hold to move', '上下滑动滚屏，长按拖动换位置');
    String get copied => _pick('Copied to this device', '已复制到手机');
    String get pasteFailed => _pick('Unable to send clipboard text. Try again.', '未能发送剪贴板文字，请重试。');
    String get pasteTooLarge => _pick(
        'Text exceeds 1 MiB. Paste it in smaller parts.',
        '文字超过 1 MiB，请分段粘贴。',
    );
    String get previousCopy => _pick('Use last copy', '使用上次复制');
    String get clipboardDenied => _pick('Allow clipboard access to paste text.', '请允许读取剪贴板后再粘贴。');
    String get selectWord => _pick('Select word', '选择文字');
    String get selectionCopy => _pick('Copy', '复制');
    String get selectionPaste => _pick('Paste', '粘贴');
    String get clipboardCopy => _pick('Copy remote', '复制远端');
    String get clipboardPaste => _pick('Paste local', '粘贴本机');
    String get imeHint => _pick('Type text for the host', '输入要发送的文字');
    String get imeCommit => _pick('Send text', '发送文字');
    String get disconnect => _pick('Disconnect', '断开连接');
    String get logout => _pick('Sign out', '退出登录');
    String get diagnostics => _pick('Diagnostics', '诊断');
    String get decoderFailedTitle => _pick('Video decoding stopped', '视频解码已停止');
    String get decoderFailedBody => _pick(
        'Hardware decoding failed and the video path closed. Reconnect to '
            'restart it.',
        '硬件解码失败，视频通道已关闭。请重新连接以恢复。',
    );
    String get hostNameLabel => _pick('Host', '主机');
    String get statusLabel => _pick('Status', '状态');
    String get framesLabel => _pick('Decoded frames', '已解码帧');
    String get failuresLabel => _pick('Decode failures', '解码失败');
    String get keyframeRequestsLabel => _pick('Keyframe requests', '关键帧请求');
    String get droppedLabel => _pick('Dropped frames', '丢弃帧');
    String get closeLabel => _pick('Close', '关闭');

    String get settingsTitle => _pick('Settings', '设置');
    String get checkUpdates => _pick('Check for updates', '检查更新');
    String get updateTitle => _pick('App update', '应用更新');
    String get checkingUpdates => _pick('Checking for updates…', '正在检查更新…');
    String installedVersion(String version, String build) =>
        _pick('Installed $version ($build)', '当前版本 $version（$build）');
    String availableVersion(String tag, String size) =>
        _pick('Update to $tag · $size MB', '可更新到 $tag · $size MB');
    String get upToDate => _pick('No newer stable version.', '暂无更新的稳定版。');
    String noUpdatePackage(String tag) => _pick(
        '$tag is out. No compatible update is available for this app yet.',
        '$tag 已发布，暂时没有匹配当前应用的更新包。',
    );
    String get releaseNotes => _pick('Release notes', '查看发布说明');
    String get allReleases => _pick('GitHub releases', '打开 GitHub 发布页');
    String get downloadApk => _pick('Download APK', '下载 APK');
    String get downloadHap => _pick('Download signed HAP', '下载已签名 HAP');
    String get downloadIpa => _pick('Download IPA', '下载 IPA');
    String get openSideStore => _pick('Open in SideStore', '用 SideStore 安装');
    String get sideStoreHint => _pick(
        'Use your configured SideStore to sign and install this IPA.',
        '请使用已配置的 SideStore 签名并安装此 IPA。',
    );
    String get sideStoreUnavailable => _pick(
        'Could not open SideStore. You can download the IPA for manual signing.',
        '无法打开 SideStore，可以下载 IPA 后自行签名安装。',
    );
    String get apkHint => _pick(
        'Open the downloaded APK and confirm the update in Android. The signing key must match.',
        '下载后打开 APK，在系统中确认更新。覆盖安装需要签名一致。',
    );
    String get hapHint => _pick(
        'Install the HAP with your HarmonyOS deployment tools. The signature must cover this device.',
        '请用鸿蒙部署工具安装 HAP，签名需适用于这台设备。',
    );
    String get updateUnavailable => _pick(
        'Could not reach GitHub. Check your connection and retry.',
        '无法连接 GitHub，请检查网络后重试。',
    );
    String get updateRateLimited => _pick(
        'GitHub has limited requests. Try again later.', 'GitHub 请求过于频繁，请稍后重试。',
    );
    String get updateInvalid => _pick(
        'Could not read the release list.', '无法读取有效的发布信息。',
    );
    String get updateVersionUnknown => _pick(
        'Could not read the installed version.', '无法读取当前应用版本。',
    );
    String get updateOpenFailed => _pick(
        'Could not open the link. Copy it to your browser.', '无法打开链接，请复制到浏览器打开。',
    );
    String get settingsServerGroup => _pick('Server', '服务器');
    String get settingsSessionGroup => _pick('Session', '会话');
    String get settingsEndpoint => _pick('Gateway URL', '网关地址');
    String get settingsCert => _pick('Cert SHA-256', '证书指纹');
    String get settingsDefaultCode => _pick('Default code', '默认会话码');
    String get settingsDefaultPairing => _pick('Default pairing', '默认配对码');
    String get settingsVerify => _pick('Verify fingerprint', '验证指纹');
    String get settingsSave => _pick('Save', '保存');
    String get settingsSaved => _pick('Saved', '已保存');
    String get settingsInvalid => _pick(
        'Invalid server address or certificate fingerprint. Nothing was saved.',
        '服务器地址或证书指纹无效，未保存。',
    );
    String get settingsResetTitle => _pick('Reset stored identity', '重置已存身份');
    String get settingsResetBody => _pick(
        'This clears the saved server, certificate, and codes from this device.',
        '将清除本设备保存的服务器、证书和会话码。',
    );
    String get importGroup => _pick('Import', '导入');
    String get importConfirm => _pick('Import', '导入');
    String get scanQr => _pick('Scan QR', '扫码导入');
    String get pasteImport => _pick('Paste import link', '粘贴导入链接');
    String get pasteCode => _pick('Paste code', '粘贴会话码');
    String get pasteCodeInvalid =>
        _pick('No valid session code on clipboard', '剪贴板中没有有效的会话码');
    String get clipboardEmpty => _pick(
        'No remote clipboard text received. Select text on the Mac and try again.',
        '没有收到新文字，请在 Mac 上选中文字后重试。',
    );
    String get clipboardEmptyLocal => _pick(
        'Local clipboard is empty. Copy some text on this device first.',
        '本机剪贴板为空，请先在本机复制文字。',
    );
    String get importedToast => _pick(
        'Imported — enter your password to connect',
        '已导入，请输入密码连接',
    );
    String get importInvalid => _pick(
        'The import link is invalid. Ask the Mac operator for a fresh code.',
        '导入链接无效，请向 Mac 操作者索取新二维码。',
    );
    String get scanTitle => _pick('Scan the code on your Mac', '扫描 Mac 上的二维码');
    String get scanManual => _pick('Enter manually instead', '改为手动输入');
    String get scanPermissionDenied => _pick(
        'Camera access is off. Enable it in system settings, or paste the import link instead.',
        '相机权限未开启。可在系统设置中开启，或改用粘贴链接导入。',
    );
    String get scanUnsupported => _pick(
        'Camera scanning is not supported on this device yet. Paste the import link or enter manually instead.',
        '此设备暂不支持扫码，请粘贴导入链接或手动输入。',
    );
    String get scanSystemButton => _pick('Open the system scanner', '打开系统扫码');
    String get scanWaiting => _pick('Opening the scanner…', '正在打开扫码…');
    String get notConfigured => _pick('Not configured', '未配置');
    String get sessionQuality => _pick('Picture quality', '画质');
    String get sessionKeyboard => _pick('Keyboard', '键盘');
    String get hideKeyboard => _pick('Hide keyboard', '收起键盘');
    String get sessionReturn => _pick('Return to session', '返回会话');
    String get sessionDisplays => _pick('Switch display', '切换显示器');
    String displayName(int number) => _pick('Display $number', '显示器 $number');
    String get macAppFullscreen => _pick('Toggle Mac app full screen', '切换 Mac 应用全屏');

    String get sessionLandscape => _pick('Rotate', '旋转');
    String get sessionFullscreen => _pick('Fullscreen', '全屏');
    String get consoleRoundTrip => _pick('Console RTT', '控制台往返');
    String get videoTarget => _pick('Video target', '目标画质');
    String get diagnosticsLog => _pick('Log', '日志');

    String reconnecting(Object attempt, Object seconds) => _pick(
        'Reconnecting (attempt $attempt, next in ${seconds}s)…',
        '重连中（第 $attempt 次，$seconds 秒后重试）…',
    );

    String get inputPaused => _pick(
        'Reconnecting… Input paused.',
        '正在重连，触控和键盘输入已暂停。',
    );

    String failureBody(String kind) => _pick(
        'The gateway rejected the connection ($kind). Retry, or ask the '
            'host operator for a fresh code.',
        '网关拒绝了连接（$kind）。请重试，或向主机操作者索取新的会话代码。',
    );
}
