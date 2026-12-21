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
    String get sessionTitle => _pick('Remote session', '远程会话');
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
