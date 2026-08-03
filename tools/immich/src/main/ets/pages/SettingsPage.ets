/**
 * SettingsPage.ets - 设置
 *
 * 账户信息（头像/邮箱）、服务器版本、登出。
 * 由 Index 顶部 showSettings 标志切换显示，非独立 router 页。
 */
import { promptAction } from '@kit.ArkUI';
import { ImmichApi } from '../network/ImmichApi';
import { SessionStore } from '../common/SessionStore';
import { ThumbnailLoader } from '../common/ThumbnailLoader';
import { Theme } from '../common/Theme';
import { Session, ServerVersionDto } from '../model/Models';

@Component
export struct SettingsPage {
  onBack: () => void = () => {};
  onLogout: () => void = () => {};

  @State private session: Session = new Session();
  @State private serverVersion: string = '查询中...';

  async aboutToAppear(): Promise<void> {
    this.session = SessionStore.getInstance().current();
    // 服务器版本
    const res = await ImmichApi.getInstance().getServerVersion();
    if (res.ok && res.data !== null) {
      this.serverVersion = `Immich ${res.data.toString()}`;
    } else {
      this.serverVersion = '版本未知';
    }
  }

  private doLogout(): void {
    promptAction.showDialog({
      title: '退出登录',
      message: '将清除本机会话，需要重新登录。',
      buttons: [
        { text: '取消', color: Theme.TEXT_SECONDARY },
        { text: '退出', color: Theme.ERROR }
      ]
    }).then(async (r) => {
      if (r.index === 1) {
        await SessionStore.getInstance().clear();
        ThumbnailLoader.clear();
        this.onLogout();
      }
    });
  }

  build() {
    Column() {
      // 顶部栏
      Row() {
        Text('‹').fontSize(24).fontColor(Theme.TEXT)
          .onClick(() => this.onBack())
        Text('设置').fontSize(17).fontWeight(FontWeight.Bold).fontColor(Theme.TEXT)
          .margin({ left: 4 })
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 14, bottom: 12 })

      Scroll() {
        Column({ space: 0 }) {
          // 账户卡片
          this.AccountCard()

          // 分组：服务器
          this.SectionTitle('服务器')
          this.InfoRow('服务器地址', this.session.serverUrl)
          this.InfoRow('服务器版本', this.serverVersion)
          this.InfoRow('账户', this.session.email)

          // 分组：外观
          this.SectionTitle('外观')
          this.InfoRow('主题', '深色（跟随系统）')
          this.InfoRow('分组粒度', '可在照片页切换')

          // 分组：关于
          this.SectionTitle('关于')
          this.InfoRow('客户端版本', '1.0.0')
          this.InfoRow('API 兼容', 'v3+')

          // 登出
          Column() {
            Button('退出登录')
              .width('100%')
              .height(48)
              .fontSize(15)
              .fontColor(Theme.ERROR)
              .backgroundColor(Theme.CARD)
              .borderRadius(10)
              .onClick(() => this.doLogout())
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 32 })

          Text(`Immich HarmonyOS 客户端 · ${new Date().getFullYear()}`)
            .fontSize(11)
            .fontColor(Theme.TEXT_TERTIARY)
            .width('100%')
            .textAlign(TextAlign.Center)
            .margin({ top: 16, bottom: 24 })
        }
        .width('100%')
      }
      .layoutWeight(1)
      .width('100%')
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Theme.BLACK)
  }

  @Builder
  AccountCard() {
    Row({ space: 14 }) {
      // 头像
      Stack({ alignContent: Alignment.Center }) {
        if (this.session.name !== '') {
          Text(this.session.name.substring(0, 1).toUpperCase())
            .fontSize(24)
            .fontWeight(FontWeight.Bold)
            .fontColor(Theme.BLACK)
        }
      }
      .width(56)
      .height(56)
      .borderRadius(28)
      .backgroundColor(Theme.BRAND)
      Column({ space: 4 }) {
        Text(this.session.name !== '' ? this.session.name : '用户')
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor(Theme.TEXT)
        Text(this.session.email)
          .fontSize(12)
          .fontColor(Theme.TEXT_SECONDARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      if (this.session.isAdmin) {
        Text('管理员')
          .fontSize(10)
          .fontColor(Theme.BRAND)
          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
          .backgroundColor(Theme.ELEVATED)
          .borderRadius(8)
      }
    }
    .width('100%')
    .padding(16)
    .backgroundColor(Theme.CARD)
    .borderRadius(12)
    .margin({ left: 16, right: 16, top: 8, bottom: 16 })
  }

  @Builder
  SectionTitle(title: string) {
    Text(title)
      .fontSize(12)
      .fontColor(Theme.TEXT_TERTIARY)
      .width('100%')
      .padding({ left: 20, top: 18, bottom: 6 })
  }

  @Builder
  InfoRow(label: string, value: string) {
    Row() {
      Text(label).fontSize(14).fontColor(Theme.TEXT)
      Blank()
      Text(value)
        .fontSize(13)
        .fontColor(Theme.TEXT_SECONDARY)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(0) // 让 Blank 收缩
        .constraintSize({ maxWidth: '60%' })
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 13, bottom: 13 })
    .backgroundColor(Theme.CARD)
  }
}
