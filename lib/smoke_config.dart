/// 仅由显式 -PsmokeBuild=true 的 Android 构建启用。
const bool kSmokeBuild = bool.fromEnvironment('XC_SMOKE');

/// 远程小测须单独启用。两个模式均只允许一个固定地址。
const bool kRemoteSmoke = kSmokeBuild && bool.fromEnvironment('XC_REMOTE_SMOKE');
const String kSmokeServerUrl = kRemoteSmoke
    ? 'https://xc-smoke.xzkb0703.xyz'
    : 'http://127.0.0.1:18212';
