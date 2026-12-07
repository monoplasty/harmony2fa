import { UIAbility } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';

export default class EntryAbility extends UIAbility {
  async onWindowStageCreate(windowStage: window.WindowStage): Promise<void> {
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
