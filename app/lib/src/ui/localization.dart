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
    String get loginError => _pick(
        'Sign-in failed. Check the password and the controller address.',
        '登录失败。请检查密码与控制器地址。',
    );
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
    String get waitingForVideo => _pick('Connected. Waiting for video…', '已连接，正在等待远程画面…');
    String get waitingForHost => _pick('Waiting for the host…', '等待主机…');
    String get safetyCodeLabel => _pick('Safety code', '安全码');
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
        'No remote clipboard text yet. Copy something on the Mac while connected to sync it.',
        '暂无远端剪贴板内容，连接期间在 Mac 上复制即可同步到手机。',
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

    String get sessionLandscape => _pick('Rotate', '旋转');
    String get sessionFullscreen => _pick('Fullscreen', '全屏');
    String get consoleRoundTrip => _pick('Console RTT', '控制台往返');
    String get videoTarget => _pick('Video target', '目标画质');
    String get diagnosticsLog => _pick('Log', '日志');

    String reconnecting(Object attempt, Object seconds) => _pick(
        'Reconnecting (attempt $attempt, next in ${seconds}s)…',
        '重连中（第 $attempt 次，$seconds 秒后重试）…',
    );

    String failureBody(String kind) => _pick(
        'The gateway rejected the connection ($kind). Retry, or ask the '
            'host operator for a fresh code.',
        '网关拒绝了连接（$kind）。请重试，或向主机操作者索取新的会话代码。',
    );
}
