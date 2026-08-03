/**
 * SettingsStore.ets - 播放器设置（单例）
 *
 * 用 @ohos.data.preferences 持久化 AppSettings，
 * 供设置页读写、播放器读取。
 */
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { AppSettings } from '../model/Models';

const STORE = 'infuse_settings';
const KEY_SETTINGS = 'settings';

export class SettingsStore {
  private static instance: SettingsStore | null = null;

  static getInstance(): SettingsStore {
    if (SettingsStore.instance === null) {
      SettingsStore.instance = new SettingsStore();
    }
    return SettingsStore.instance;
  }

  private store: preferences.Preferences | null = null;
  private settings: AppSettings = new AppSettings();

  async init(context: common.UIAbilityContext): Promise<void> {
    if (this.store !== null) {
      return;
    }
    this.store = await preferences.getPreferences(context, STORE);
    const raw = await this.store.get(KEY_SETTINGS, '') as string;
    if (raw !== '') {
      try {
        this.settings = AppSettings.fromJson(JSON.parse(raw) as object);
      } catch (e) {
        // 保持默认
      }
    }
  }

  get(): AppSettings {
    return this.settings;
  }

  /** 修改某个字段并持久化。key 用字符串避免闭包 this 问题。 */
  async update(mutator: (s: AppSettings) => void): Promise<void> {
    mutator(this.settings);
    if (this.store) {
      await this.store.put(KEY_SETTINGS, JSON.stringify(this.settings));
      await this.store.flush();
    }
  }

  async setTmdbKey(key: string): Promise<void> {
    await this.update((s: AppSettings) => { s.tmdbKey = key; });
  }
}
