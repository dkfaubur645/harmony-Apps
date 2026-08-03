/**
 * Index.ets - 主入口
 *
 * 判断登录态：未登录渲染 LoginPage，已登录渲染 4 标签主框架
 * （照片 / 搜索 / 资料库 / 相册）。底部自定义真黑 TabBar。
 */
import { common } from '@kit.AbilityKit';
import { SessionStore } from '../common/SessionStore';
import { Theme } from '../common/Theme';
import { LoginPage } from './LoginPage';
import { PhotosTab } from './PhotosTab';
import { SearchTab } from './SearchTab';
import { LibraryTab } from './LibraryTab';
import { AlbumsTab } from './AlbumsTab';
import { SettingsPage } from './SettingsPage';

@Component
@Entry
struct Index {
  @State private loggedIn: boolean = false;
  @State private activeTab: number = 0; // 0 照片 / 1 搜索 / 2 资料库 / 3 相册
  @State private showSettings: boolean = false;

  async aboutToAppear(): Promise<void> {
    const context = getContext(this) as common.UIAbilityContext;
    await SessionStore.getInstance().init(context);
    this.loggedIn = SessionStore.getInstance().isLoggedIn();
  }

  private onLoginSuccess(): void {
    this.loggedIn = true;
  }

  build() {
    if (!this.loggedIn) {
      LoginPage({ onLoginSuccess: () => this.onLoginSuccess() })
    } else if (this.showSettings) {
      SettingsPage({ onBack: () => { this.showSettings = false; }, onLogout: () => {
        this.loggedIn = false;
        this.showSettings = false;
        this.activeTab = 0;
      } })
    } else {
      Column() {
        // 内容区
        Stack() {
          if (this.activeTab === 0) {
            PhotosTab({ onOpenSettings: () => { this.showSettings = true; } })
          } else if (this.activeTab === 1) {
            SearchTab()
          } else if (this.activeTab === 2) {
            LibraryTab()
          } else {
            AlbumsTab()
          }
        }
        .layoutWeight(1)
        .width('100%')

        this.BottomBar()
      }
      .width('100%')
      .height('100%')
      .backgroundColor(Theme.BLACK)
    }
  }

  @Builder
  BottomBar() {
    Row({ space: 0 }) {
      this.TabItem('照片', '🖼️', 0)
      this.TabItem('搜索', '🔍', 1)
      this.TabItem('资料库', '📚', 2)
      this.TabItem('相册', ' albums', 3) // 文字回退
      this.TabItem('设置', '⚙️', 4)
    }
    .width('100%')
    .height(60)
    .backgroundColor(Theme.CARD)
    .border({ width: { top: 0.5 }, color: Theme.DIVIDER })
  }

  @Builder
  TabItem(label: string, icon: string, idx: number) {
    Column({ space: 4 }) {
      Text(this.tabIcon(idx))
        .fontSize(20)
        .opacity(this.activeTab === idx ? 1 : 0.5)
      Text(label)
        .fontSize(10)
        .fontColor(this.activeTab === idx ? Theme.BRAND : Theme.TEXT_SECONDARY)
        .fontWeight(this.activeTab === idx ? FontWeight.Medium : FontWeight.Normal)
    }
    .layoutWeight(1)
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .onClick(() => {
      if (idx === 4) {
        this.showSettings = true;
      } else {
        this.activeTab = idx;
      }
    })
  }

  private tabIcon(idx: number): string {
    switch (idx) {
      case 0: return '🖼️';
      case 1: return '🔍';
      case 2: return '📚';
      case 3: return '🗂️';
      case 4: return '⚙️';
      default: return '';
    }
  }
}
