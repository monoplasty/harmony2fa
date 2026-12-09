import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';

export const THEME_STORAGE_KEY = 'authColorMode';
const PREFERENCE_NAME = 'appearance';
const COLOR_MODE_KEY = 'color_mode';

export function updateTheme(context: common.Context, mode: ConfigurationConstant.ColorMode): void {
  context.getApplicationContext().setColorMode(mode);
  AppStorage.setOrCreate(THEME_STORAGE_KEY, mode);
}

export async function restoreTheme(context: common.UIAbilityContext): Promise<void> {
  const store = await preferences.getPreferences(context, PREFERENCE_NAME);
  const mode = await store.get(COLOR_MODE_KEY, ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET);
  if (mode === ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT ||
    mode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK) {
    updateTheme(context, mode);
  }
}

export async function saveTheme(context: common.Context, mode: ConfigurationConstant.ColorMode): Promise<void> {
  const store = await preferences.getPreferences(context, PREFERENCE_NAME);
  await store.put(COLOR_MODE_KEY, mode);
  await store.flush();
  updateTheme(context, mode);
}
