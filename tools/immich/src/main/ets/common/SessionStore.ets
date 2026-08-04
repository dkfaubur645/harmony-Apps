/**
 * SessionStore.ets - 会话持久化（单例）
 *
 * 用 @ohos.data.preferences 保存 {serverUrl, email, accessToken, userId, name}，
 * 供 LoginPage 写入、Index 判断登录态、ImmichApi 读取。
 */
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { ImmichApi } from '../network/ImmichApi';
import { Session } from '../model/Models';

const STORE = 'immich_session';
const KEY_SESSION = 'session';

export class SessionStore {
  private static instance: SessionStore | null = null;

  static getInstance(): SessionStore {
    if (SessionStore.instance === null) {
      SessionStore.instance = new SessionStore();
    }
    return SessionStore.instance;
  }

  private store: preferences.Preferences | null = null;
  private session: Session = new Session();
  private apiKey: string = '';

  async init(context: common.UIAbilityContext): Promise<void> {
    if (this.store !== null) {
      return;
    }
    this.store = await preferences.getPreferences(context, STORE);
    const raw = await this.store.get(KEY_SESSION, '') as string;
    if (raw !== '') {
      try {
        const obj = JSON.parse(raw) as Record<string, Object>;
        this.session.serverUrl = (obj['serverUrl'] ?? '') as string;
        this.session.email = (obj['email'] ?? '') as string;
        this.session.accessToken = (obj['accessToken'] ?? '') as string;
        this.session.userId = (obj['userId'] ?? '') as string;
        this.session.name = (obj['name'] ?? '') as string;
        this.session.isAdmin = Boolean(obj['isAdmin']);
        this.apiKey = (obj['apiKey'] ?? '') as string;
      } catch (e) {
        // 解析失败保持空会话
      }
    }
    this.applyToApi();
  }

  current(): Session {
    return this.session;
  }

  isLoggedIn(): boolean {
    return this.session.isLoggedIn();
  }

  async save(serverUrl: string, email: string, accessToken: string,
             userId: string, name: string, isAdmin: boolean, apiKey: string = ''): Promise<void> {
    this.session.serverUrl = serverUrl;
    this.session.email = email;
    this.session.accessToken = accessToken;
    this.session.userId = userId;
    this.session.name = name;
    this.session.isAdmin = isAdmin;
    this.apiKey = apiKey;
    await this.persist();
    this.applyToApi();
  }

  async clear(): Promise<void> {
    this.session = new Session();
    this.apiKey = '';
    if (this.store) {
      await this.store.delete(KEY_SESSION);
      await this.store.flush();
    }
    this.applyToApi();
  }

  private applyToApi(): void {
    ImmichApi.getInstance().configure(
      this.session.serverUrl,
      this.session.accessToken,
      this.apiKey
    );
  }

  private async persist(): Promise<void> {
    if (!this.store) {
      return;
    }
    const obj: Record<string, Object> = {};
    obj['serverUrl'] = this.session.serverUrl;
    obj['email'] = this.session.email;
    obj['accessToken'] = this.session.accessToken;
    obj['userId'] = this.session.userId;
    obj['name'] = this.session.name;
    obj['isAdmin'] = this.session.isAdmin;
    obj['apiKey'] = this.apiKey;
    await this.store.put(KEY_SESSION, JSON.stringify(obj));
    await this.store.flush();
  }
}
