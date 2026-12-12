// Copyright (c) Files Community
// Licensed under the MIT License.

public enum BackgroundSettings {
    private static let appEnvironmentName = "cd_app_env_placeholder"

    public static let closeToBackgroundKey = "CloseToBackground"
    public static let closeToBackgroundDefault =
        !appEnvironmentName.hasPrefix("cd_") && appEnvironmentName.lowercased() != "dev"
    public static let showSystemTrayIconKey = "ShowSystemTrayIcon"
    public static let showSystemTrayIconDefault = true
}
