/**
 * LoginPage.ets - 服务器连接 + 登录
 *
 * 流程：输入服务器 URL → ping 校验 → 邮箱密码登录 → 写入 SessionStore。
 * 成功后回调 onLoginSuccess 触发 Index 切换到主框架。
 */
import { promptAction } from '@kit.ArkUI';
import { ImmichApi } from '../network/ImmichApi';
import { SessionStore } from '../common/SessionStore';
import { Theme } from '../common/Theme';

@Component
export struct LoginPage {
  onLoginSuccess: () => void = () => {};

  @State private serverUrl: string = 'http://';
  @State private email: string = '';
  @State private password: string = '';
  @State private loading: boolean = false;
  @State private showDemo: boolean = true;

  private async doLogin(): Promise<void> {
    const url = this.serverUrl.trim();
    if (url === '' || !url.startsWith('http')) {
      promptAction.showToast({ message: '请输入有效的服务器地址' });
      return;
    }
    if (this.email.trim() === '' || this.password === '') {
      promptAction.showToast({ message: '请输入邮箱和密码' });
      return;
    }
    this.loading = true;
    try {
      // 1. ping 校验连通性
      const pingRes = await ImmichApi.getInstance().ping(url);
      if (!pingRes.ok) {
        promptAction.showToast({ message: `无法连接服务器: ${pingRes.error}` });
        this.loading = false;
        return;
      }
      // 2. 登录
      const loginRes = await ImmichApi.getInstance().login(url, this.email.trim(), this.password);
      if (!loginRes.ok || loginRes.data === null) {
        promptAction.showToast({ message: loginRes.error });
        this.loading = false;
        return;
      }
      // 3. 持久化
      const lr = loginRes.data;
      await SessionStore.getInstance().save(url, this.email.trim(),
        lr.accessToken, lr.userId, lr.name, lr.isAdmin);
      promptAction.showToast({ message: `欢迎，${lr.name}` });
      this.onLoginSuccess();
    } catch (e) {
      promptAction.showToast({ message: `登录异常: ${(e as Error).message}` });
    } finally {
      this.loading = false;
    }
  }

  /** 使用官方 demo 填充 */
  private useDemo(): void {
    this.serverUrl = 'https://demo.immich.app';
    this.email = 'demo@immich.app';
    this.password = 'demo';
    this.showDemo = false;
  }

  build() {
    Column({ space: 0 }) {
      // 顶部 Logo 区
      Column({ space: 12 }) {
        Stack({ alignContent: Alignment.Center }) {
          Text('🖼️').fontSize(56)
        }
        .width(96)
        .height(96)
        .borderRadius(24)
        .backgroundColor(Theme.CARD)
        Text('Immich')
          .fontSize(32)
          .fontWeight(FontWeight.Bold)
          .fontColor(Theme.TEXT)
        Text('连接你的自托管照片库')
          .fontSize(14)
          .fontColor(Theme.TEXT_SECONDARY)
      }
      .width('100%')
      .padding({ top: 72, bottom: 40 })
      .justifyContent(FlexAlign.Center)

      // 表单区
      Column({ space: 16 }) {
        // 服务器 URL
        Column({ space: 6 }) {
          Text('服务器地址').fontSize(12).fontColor(Theme.TEXT_SECONDARY)
          TextInput({ placeholder: 'http(s)://host:2283', text: this.serverUrl })
            .height(48)
            .fontSize(15)
            .fontColor(Theme.TEXT)
            .backgroundColor(Theme.CARD)
            .borderRadius(10)
            .padding({ left: 14, right: 14 })
            .onChange((v: string) => { this.serverUrl = v; })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        // 邮箱
        Column({ space: 6 }) {
          Text('邮箱').fontSize(12).fontColor(Theme.TEXT_SECONDARY)
          TextInput({ placeholder: 'you@example.com', text: this.email })
            .height(48)
            .fontSize(15)
            .fontColor(Theme.TEXT)
            .backgroundColor(Theme.CARD)
            .borderRadius(10)
            .padding({ left: 14, right: 14 })
            .type(InputType.Email)
            .onChange((v: string) => { this.email = v; })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        // 密码
        Column({ space: 6 }) {
          Text('密码').fontSize(12).fontColor(Theme.TEXT_SECONDARY)
          TextInput({ placeholder: '••••••••', text: this.password })
            .height(48)
            .fontSize(15)
            .fontColor(Theme.TEXT)
            .backgroundColor(Theme.CARD)
            .borderRadius(10)
            .padding({ left: 14, right: 14 })
            .type(InputType.Password)
            .onChange((v: string) => { this.password = v; })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        // 登录按钮
        Button(this.loading ? '登录中...' : '登录')
          .width('100%')
          .height(50)
          .fontSize(16)
          .fontColor(Theme.BLACK)
          .backgroundColor(Theme.BRAND)
          .borderRadius(10)
          .enabled(!this.loading)
          .margin({ top: 8 })
          .onClick(() => this.doLogin())

        // Demo 提示
        if (this.showDemo) {
          Row({ space: 6 }) {
            Text('没有服务器？').fontSize(12).fontColor(Theme.TEXT_TERTIARY)
            Text('使用官方 Demo 填充').fontSize(12).fontColor(Theme.BRAND)
              .onClick(() => this.useDemo())
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
          .margin({ top: 4 })
        }
      }
      .width('100%')
      .padding({ left: 24, right: 24 })

      Blank()

      // 底部说明
      Text('v3+ 兼容 · 隐私优先 · 自托管')
        .fontSize(11)
        .fontColor(Theme.TEXT_TERTIARY)
        .margin({ bottom: 24 })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Theme.BLACK)
  }
}
