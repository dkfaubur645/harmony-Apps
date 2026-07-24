import { ThemeOptionItem } from './NvrStreamShared';

@Component
export struct SettingsHomeScreen {
  storagePathInput: string = '';
  recordingQualityInput: string = '1080p';
  recordingDurationInput: string = '30';
  appearanceThemeMode: string = 'light';
  rtmpUrlInput: string = '';
  rtmpStreamKeyInput: string = '';
  rtmpUsernameInput: string = '';
  rtmpPasswordInput: string = '';
  rtmpAudioEnabled: boolean = true;
  rtmpAutoStreamEnabled: boolean = false;
  @Prop bgColor: string = '#F7F8FA';
  @Prop surfaceColor: string = '#FFFFFF';
  @Prop surfaceVariantColor: string = '#F0F1F5';
  @Prop onSurfaceColor: string = '#1B1B1D';
  @Prop onSurfaceVariantColor: string = '#6B6F76';
  @Prop accentColor: string = '#20B486';
  @Prop onPrimaryColor: string = '#FFFFFF';
  @Prop outlineVariantColor: string = '#E0E2E8';
  onStoragePathChange: (v: string) => void = () => {};
  onRecordingQualityChange: (v: string) => void = () => {};
  onRecordingDurationChange: (v: string) => void = () => {};
  onThemeModeChange: (v: string) => void = () => {};
  onRtmpUrlChange: (v: string) => void = () => {};
  onRtmpStreamKeyChange: (v: string) => void = () => {};
  onRtmpUsernameChange: (v: string) => void = () => {};
  onRtmpPasswordChange: (v: string) => void = () => {};
  onRtmpAudioEnabledChange: (v: boolean) => void = () => {};
  onRtmpAutoStreamChange: (v: boolean) => void = () => {};
  onClearRecordings: () => void = () => {};
  onManageRtmpSettings: () => void = () => {};
  @State showPassword: boolean = false;
  @Prop bgPlaybackEnabled: boolean = false;
  onBgPlaybackChange: (enabled: boolean) => void = () => {};
  appLockEnabled: boolean = false;
  onAppLockChange: (enabled: boolean) => void = () => {};
  onSelectStoragePath: () => void = () => {};

  build(): void {
    Column() {
        // Appearance
        Text($r('app.string.section_appearance'))
          .fontSize(16)
          .fontColor(this.onSurfaceVariantColor)
          .fontWeight(FontWeight.Medium)
          .margin({ top: 16, bottom: 10 })

        // Theme selector
        Row() {
          Text($r('app.string.settings_theme'))
            .fontSize(16)
            .fontColor(this.onSurfaceColor)
            .fontWeight(FontWeight.Bold)
            .width(46)

          Row({ space: 3 }) {
            ForEach([
              { value: 'system', label: getContext(this).resourceManager.getStringByNameSync('theme_system') },
              { value: 'light', label: getContext(this).resourceManager.getStringByNameSync('theme_light') },
              { value: 'dark', label: getContext(this).resourceManager.getStringByNameSync('theme_dark') },
            ], (item: ThemeOptionItem) => {
              Text(item.label)
                .fontSize(14)
                .fontColor(this.onSurfaceColor)
                .fontWeight(this.appearanceThemeMode === item.value ? FontWeight.Bold : FontWeight.Medium)
                .layoutWeight(1)
                .height(34)
                .textAlign(TextAlign.Center)
                .backgroundColor(this.appearanceThemeMode === item.value ? this.surfaceColor : Color.Transparent)
                .borderRadius(10)
                .onClick(() => this.onThemeModeChange(item.value))
            })
          }
          .layoutWeight(1)
          .backgroundColor(this.surfaceVariantColor)
          .borderRadius(12)
          .padding({ left: 2, right: 2, top: 2, bottom: 2 })
        }
        .width('100%')
        .borderRadius(24)
        .backgroundColor(this.surfaceColor)
        .padding({ left: 18, right: 18, top: 16, bottom: 16 })

        // Device options
        Text($r('app.string.section_device_options'))
          .fontSize(16)
          .fontColor(this.onSurfaceVariantColor)
          .fontWeight(FontWeight.Medium)
          .margin({ top: 16, bottom: 10 })

        Column() {
          // Storage path
          Column() {
            Text($r('app.string.settings_storage_path'))
              .fontSize(14)
              .fontColor(this.onSurfaceColor)
              .fontWeight(FontWeight.Medium)
              .width('100%')
              .textAlign(TextAlign.Start)
            Row() {
              Text(this.storagePathInput || $r('app.string.storage_path_hint'))
                .fontSize(14)
                .fontColor(this.storagePathInput ? this.onSurfaceColor : this.onSurfaceVariantColor)
                .layoutWeight(1)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text($r('app.string.action_select'))
                .fontSize(12)
                .fontColor(this.accentColor)
                .fontWeight(FontWeight.Medium)
            }
            .width('100%')
            .borderRadius(12)
            .border({ width: 1, color: this.outlineVariantColor })
            .backgroundColor(this.surfaceVariantColor)
            .padding({ left: 14, right: 14, top: 12, bottom: 12 })
            .margin({ top: 6 })
            .onClick(() => this.onSelectStoragePath())
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 10, bottom: 10 })

          Divider().color(this.outlineVariantColor).margin({ left: 16, right: 16 })

          // Recording quality
          Column() {
            Text($r('app.string.settings_recording_quality'))
              .fontSize(14)
              .fontColor(this.onSurfaceColor)
              .fontWeight(FontWeight.Medium)
              .width('100%')
              .textAlign(TextAlign.Start)
            Row({ space: 8 }) {
              ForEach(['4K', '1080p', '720p', '480p'], (option: string) => {
                Text(option)
                  .fontSize(14)
                  .fontColor(this.recordingQualityInput === option ? this.onPrimaryColor : this.onSurfaceVariantColor)
                  .fontWeight(this.recordingQualityInput === option ? FontWeight.Medium : FontWeight.Normal)
                  .layoutWeight(1)
                  .textAlign(TextAlign.Center)
                  .padding({ top: 8, bottom: 8 })
                  .backgroundColor(this.recordingQualityInput === option ? this.accentColor : this.surfaceVariantColor)
                  .borderRadius(20)
                  .onClick(() => this.onRecordingQualityChange(option))
              })
            }
            .width('100%')
            .margin({ top: 8 })
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 10, bottom: 10 })

          Divider().color(this.outlineVariantColor).margin({ left: 16, right: 16 })

          // Recording duration
          Column() {
            Text($r('app.string.settings_recording_duration'))
              .fontSize(14)
              .fontColor(this.onSurfaceColor)
              .fontWeight(FontWeight.Medium)
              .width('100%')
              .textAlign(TextAlign.Start)
            TextInput({ text: this.recordingDurationInput, placeholder: $r('app.string.duration_hint') })
              .fontSize(14)
              .fontColor(this.onSurfaceColor)
              .backgroundColor(Color.Transparent)
              .type(InputType.Number)
              .width('100%')
              .margin({ top: 6 })
              .onChange((v: string) => this.onRecordingDurationChange(v))
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 10, bottom: 10 })
        }
        .width('100%')
        .borderRadius(20)
        .backgroundColor(this.surfaceColor)

        // Background playback toggle
        Row() {
          Column() {
            Text($r('app.string.settings_bg_playback'))
              .fontSize(16)
              .fontColor(this.onSurfaceColor)
              .fontWeight(FontWeight.Medium)
            Text($r('app.string.settings_bg_playback_desc'))
              .fontSize(12)
              .fontColor(this.onSurfaceVariantColor)
              .margin({ top: 4 })
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
          Toggle({ type: ToggleType.Switch, isOn: this.bgPlaybackEnabled })
            .onChange((v: boolean) => { this.onBgPlaybackChange(v); })
        }
        .width('100%')
        .borderRadius(20)
        .backgroundColor(this.surfaceColor)
        .padding(16)
        .margin({ top: 10 })

        // RTMP
        Text($r('app.string.section_rtmp'))
          .fontSize(16)
          .fontColor(this.onSurfaceVariantColor)
          .fontWeight(FontWeight.Medium)
          .margin({ top: 16, bottom: 10 })

        Column() {
          this.SettingsTextField($r('app.string.rtmp_server_addr'), $r('app.string.rtmp_server_hint'), this.rtmpUrlInput, this.onRtmpUrlChange, false)
          Divider().color(this.outlineVariantColor).margin({ left: 16, right: 16 })
          this.SettingsTextField($r('app.string.rtmp_stream_key'), $r('app.string.rtmp_stream_key_hint'), this.rtmpStreamKeyInput, this.onRtmpStreamKeyChange, false)
          Divider().color(this.outlineVariantColor).margin({ left: 16, right: 16 })
          this.SettingsTextField($r('app.string.rtmp_auth_username'), $r('app.string.field_optional'), this.rtmpUsernameInput, this.onRtmpUsernameChange, false)
          Divider().color(this.outlineVariantColor).margin({ left: 16, right: 16 })
          this.SettingsTextField($r('app.string.rtmp_auth_password'), $r('app.string.field_optional'), this.rtmpPasswordInput, this.onRtmpPasswordChange, !this.showPassword)
        }
        .width('100%')
        .borderRadius(20)
        .backgroundColor(this.surfaceColor)

        // Auto stream toggle
        Row() {
          Column() {
            Text($r('app.string.settings_ask_rtmp'))
              .fontSize(16)
              .fontColor(this.onSurfaceColor)
              .fontWeight(FontWeight.Medium)
            Text($r('app.string.settings_ask_rtmp_desc'))
              .fontSize(12)
              .fontColor(this.onSurfaceVariantColor)
              .margin({ top: 4 })
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
          Toggle({ type: ToggleType.Switch, isOn: this.rtmpAutoStreamEnabled })
            .onChange((v: boolean) => this.onRtmpAutoStreamChange(v))
        }
        .width('100%')
        .borderRadius(20)
        .backgroundColor(this.surfaceColor)
        .padding(16)
        .margin({ top: 10 })

        // App lock toggle
        Row() {
          Column() {
            Text($r('app.string.settings_app_lock'))
              .fontSize(16)
              .fontColor(this.onSurfaceColor)
              .fontWeight(FontWeight.Medium)
            Text($r('app.string.settings_app_lock_desc'))
              .fontSize(12)
              .fontColor(this.onSurfaceVariantColor)
              .margin({ top: 4 })
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
          Toggle({ type: ToggleType.Switch, isOn: this.appLockEnabled })
            .onChange((v: boolean) => this.onAppLockChange(v))
        }
        .width('100%')
        .borderRadius(20)
        .backgroundColor(this.surfaceColor)
        .padding(16)
        .margin({ top: 10 })

        // RTMP settings manager
        Column() {
          Text($r('app.string.rtmp_settings_manager'))
            .fontSize(16)
            .fontColor(this.onSurfaceColor)
            .fontWeight(FontWeight.Medium)
          Text($r('app.string.rtmp_settings_manager_desc'))
            .fontSize(14)
            .fontColor(this.onSurfaceVariantColor)
            .margin({ top: 4 })
        }
        .width('100%')
        .borderRadius(18)
        .backgroundColor(this.surfaceColor)
        .padding(16)
        .margin({ top: 10 })
        .onClick(() => this.onManageRtmpSettings())

        // Clear recordings
        Text($r('app.string.clear_recordings'))
          .fontSize(16)
          .fontColor('#FFFFFF')
          .fontWeight(FontWeight.Bold)
          .width('100%')
          .textAlign(TextAlign.Center)
          .padding({ top: 16, bottom: 16 })
          .backgroundColor('#FF0000')
          .borderRadius(16)
          .margin({ top: 16 })
          .onClick(() => this.onClearRecordings())
      }
      .width('100%')
      .padding({ left: 20, right: 20, bottom: 120 })
      .backgroundColor(this.bgColor)
  }

  @Builder
  SettingsTextField(label: Resource, hint: Resource, value: string, onChange: (v: string) => void, password: boolean) {
    Column() {
      Text(label)
        .fontSize(14)
        .fontColor(this.onSurfaceColor)
        .fontWeight(FontWeight.Medium)
        .width('100%')
        .textAlign(TextAlign.Start)
      if (password) {
        TextInput({ text: value, placeholder: hint })
          .fontSize(14)
          .fontColor(this.onSurfaceColor)
          .type(InputType.Password)
          .backgroundColor(Color.Transparent)
          .width('100%')
          .margin({ top: 6 })
          .onChange((v: string) => onChange(v))
      } else {
        TextInput({ text: value, placeholder: hint })
          .fontSize(14)
          .fontColor(this.onSurfaceColor)
          .backgroundColor(Color.Transparent)
          .width('100%')
          .margin({ top: 6 })
          .onChange((v: string) => onChange(v))
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 10, bottom: 10 })
  }
}
