import { AbilityConstant, Configuration, ConfigurationConstant, UIAbility, Want, wantAgent } from '@kit.AbilityKit';
import type { WantAgent } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { PrefStore } from '../utils/PrefStore';

const DOMAIN = 0x0001;
const TAG = 'EntryAbility';

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, TAG, 'onCreate');
    AppStorage.setOrCreate('currentColorMode', ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT);
    AppStorage.setOrCreate('isAppForeground', true);
  }

  onDestroy(): void {
    hilog.info(DOMAIN, TAG, 'onDestroy');
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    hilog.info(DOMAIN, TAG, 'onWindowStageCreate');
    this.applySavedThemeMode();
    windowStage.loadContent('pages/MainPage', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, TAG, `loadContent failed: ${JSON.stringify(err)}`);
        return;
      }
      hilog.info(DOMAIN, TAG, 'loadContent succeeded');
    });
  }

  onWindowStageDestroy(): void {
    hilog.info(DOMAIN, TAG, 'onWindowStageDestroy');
  }

  onForeground(): void {
    hilog.info(DOMAIN, TAG, 'onForeground');
    console.info('EntryAbility onForeground: setting isAppForeground=true');
    AppStorage.setOrCreate('isAppForeground', true);
    backgroundTaskManager.stopBackgroundRunning(this.context).then(() => {
      hilog.info(DOMAIN, TAG, 'stopBackgroundRunning succeeded');
    }).catch((e: Error) => {
      hilog.error(DOMAIN, TAG, `stopBackgroundRunning failed: ${e.message}`);
    });
  }

  onBackground(): void {
    hilog.info(DOMAIN, TAG, 'onBackground');
    console.info('EntryAbility onBackground: setting isAppForeground=false');
    AppStorage.setOrCreate('isAppForeground', false);
    const wantBg = AppStorage.get<boolean>('wantBackgroundPlayback') ?? false;
    if (wantBg) {
      const wantAgentInfo: wantAgent.WantAgentInfo = {
        wants: [{ bundleName: 'com.razor.app', abilityName: 'EntryAbility' }],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: 0,
        actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG],
      };
      wantAgent.getWantAgent(wantAgentInfo).then((wantAgentObj: WantAgent) => {
        const bgMode: string[] = ['audioPlayback'];
        backgroundTaskManager.startBackgroundRunning(this.context, bgMode, wantAgentObj)
          .then(() => {
            hilog.info(DOMAIN, TAG, 'startBackgroundRunning AUDIO_PLAYBACK succeeded');
          })
          .catch((e: Error) => {
            hilog.error(DOMAIN, TAG, `startBackgroundRunning failed: ${e.message}`);
          });
      }).catch((e: Error) => {
        hilog.error(DOMAIN, TAG, `getWantAgent failed: ${e.message}`);
      });
    }
  }

  onConfigurationUpdate(newConfig: Configuration): void {
    hilog.info(DOMAIN, TAG, `onConfigurationUpdate: colorMode=${newConfig.colorMode}`);
    AppStorage.setOrCreate('currentColorMode', newConfig.colorMode);
  }

  private async applySavedThemeMode(): Promise<void> {
    try {
      const prefs = new PrefStore(this.context);
      const mode = await prefs.getString('appearance_theme_mode', 'light');
      const appContext = this.context.getApplicationContext();
      if (mode === 'system') {
        appContext.setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET);
      } else if (mode === 'dark') {
        appContext.setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_DARK);
      } else {
        appContext.setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT);
      }
      hilog.info(DOMAIN, TAG, `applySavedThemeMode: ${mode}`);
    } catch (e) {
      hilog.warn(DOMAIN, TAG, `applySavedThemeMode failed: ${(e as Error).message}`);
    }
  }
}
