import { Configuration, UIAbility } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { restoreTheme, THEME_STORAGE_KEY } from '../platform/AppTheme';

export default class EntryAbility extends UIAbility {
  onConfigurationUpdate(config: Configuration): void {
    if (config.colorMode !== undefined) {
      AppStorage.setOrCreate(THEME_STORAGE_KEY, config.colorMode);
    }
  }

  async onWindowStageCreate(windowStage: window.WindowStage): Promise<void> {
    this.onConfigurationUpdate(this.context.config);
    try {
      await restoreTheme(this.context);
    } catch (_) {
      hilog.warn(0x0000, 'OfflineAuth', 'Saved theme could not be restored');
    }

    try {
      const mainWindow = await windowStage.getMainWindow();
      await mainWindow.setWindowPrivacyMode(true);
    } catch (_) {
      hilog.warn(0x0000, 'OfflineAuth', 'Window privacy mode could not be enabled');
    }

    try {
      await windowStage.loadContent('pages/Index');
    } catch (_) {
      hilog.error(0x0000, 'OfflineAuth', 'Main page could not be loaded');
    }
  }
}
