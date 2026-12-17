import 'config.dart';

/// "0.1.0 · build 32". The build number is the one Supabase uses to decide who must update.
/// (Android's own version code adds 1000 on 32-bit phones, so it is not shown.)
String appVersionLabel(String version, String androidVersionCode) =>
    AppConfig.buildNumber > 0 ? '$version · build ${AppConfig.buildNumber}' : '$version ($androidVersionCode)';
