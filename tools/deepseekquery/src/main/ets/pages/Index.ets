/**
 * DeepSeek API 余额查询工具
 * 支持多个 API Key 列表管理，每个 Key 可设置备注
 * 接口: GET https://api.deepseek.com/user/balance
 */
import { http } from '@kit.NetworkKit'
import { preferences } from '@kit.ArkData'
import { common } from '@kit.AbilityKit'
import { promptAction } from '@kit.ArkUI'

const PREF_NAME = 'deepseek_query'
const KEY_KEY_LIST = 'key_list'
const DEEPSEEK_USER_URL = 'https://api.deepseek.com/user/balance'

interface KeyItem {
  id: string
  apiKey: string
  remark: string
}

interface QueryResult {
  loading: boolean
  isAvailable: boolean
  balance: string
  currency: string
  error: string
  rawJson: string
  queriedAt: number
}

@Entry
@Component
struct Index {
  @State keyList: KeyItem[] = []
  @State results: Map<string, QueryResult> = new Map()
  @State showAddDialog: boolean = false
  @State newKey: string = ''
  @State newRemark: string = ''
  @State editingId: string = ''
  @State editingRemark: string = ''
  @State showEditDialog: boolean = false
  @State showKeys: Map<string, boolean> = new Map()

  private context = this.getUIContext().getHostContext() as common.UIAbilityContext
  private nextId: number = 0

  async aboutToAppear(): Promise<void> {
    await this.loadKeyList()
  }

  private genId(): string {
    this.nextId++
    return `key_${Date.now()}_${this.nextId}`
  }

  private async loadKeyList(): Promise<void> {
    try {
      const pref = await preferences.getPreferences(this.context, PREF_NAME)
      const json = await pref.get(KEY_KEY_LIST, '') as string
      if (json.length > 0) {
        const arr = JSON.parse(json) as KeyItem[]
        this.keyList = arr
        // 初始化结果 map 和显示状态 map
        const rMap = new Map<string, QueryResult>()
        const kMap = new Map<string, boolean>()
        for (const item of arr) {
          rMap.set(item.id, {
            loading: false, isAvailable: false, balance: '—',
            currency: 'CNY', error: '', rawJson: '', queriedAt: 0
          })
          kMap.set(item.id, false)
        }
        this.results = rMap
        this.showKeys = kMap
      }
    } catch (e) {
      console.error('Failed to load key list: ' + JSON.stringify(e))
    }
  }

  private async saveKeyList(): Promise<void> {
    try {
      const pref = await preferences.getPreferences(this.context, PREF_NAME)
      await pref.put(KEY_KEY_LIST, JSON.stringify(this.keyList))
      await pref.flush()
    } catch (e) {
      console.error('Failed to save key list: ' + JSON.stringify(e))
    }
  }

  private async addKey(): Promise<void> {
    const key = this.newKey.trim()
    if (key.length === 0) {
      promptAction.showToast({ message: '请输入 API Key' })
      return
    }
    // 检查重复
    for (const item of this.keyList) {
      if (item.apiKey === key) {
        promptAction.showToast({ message: '该 API Key 已存在' })
        return
      }
    }
    const item: KeyItem = {
      id: this.genId(),
      apiKey: key,
      remark: this.newRemark.trim()
    }
    this.keyList = [...this.keyList, item]
    const rMap = new Map(this.results)
    rMap.set(item.id, {
      loading: false, isAvailable: false, balance: '—',
      currency: 'CNY', error: '', rawJson: '', queriedAt: 0
    })
    this.results = rMap
    const kMap = new Map(this.showKeys)
    kMap.set(item.id, false)
    this.showKeys = kMap
    await this.saveKeyList()
    this.newKey = ''
    this.newRemark = ''
    this.showAddDialog = false
    promptAction.showToast({ message: '已添加' })
  }

  private async deleteKey(id: string): Promise<void> {
    this.keyList = this.keyList.filter((item: KeyItem) => item.id !== id)
    const rMap = new Map(this.results)
    rMap.delete(id)
    this.results = rMap
    const kMap = new Map(this.showKeys)
    kMap.delete(id)
    this.showKeys = kMap
    await this.saveKeyList()
    promptAction.showToast({ message: '已删除' })
  }

  private async saveRemark(): Promise<void> {
    const idx = this.keyList.findIndex((item: KeyItem) => item.id === this.editingId)
    if (idx >= 0) {
      this.keyList[idx].remark = this.editingRemark.trim()
      this.keyList = [...this.keyList]
      await this.saveKeyList()
    }
    this.showEditDialog = false
    this.editingId = ''
    this.editingRemark = ''
    promptAction.showToast({ message: '备注已保存' })
  }

  private async queryOne(id: string): Promise<void> {
    const item = this.keyList.find((k: KeyItem) => k.id === id)
    if (!item) return

    this.updateResult(id, {
      loading: true, error: '', isAvailable: false,
      balance: '—', currency: 'CNY', rawJson: '', queriedAt: 0
    })

    const httpRequest = http.createHttp()
    try {
      const response = await httpRequest.request(DEEPSEEK_USER_URL, {
        method: http.RequestMethod.GET,
        header: {
          'Authorization': `Bearer ${item.apiKey.trim()}`,
          'Content-Type': 'application/json'
        },
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 15000,
        readTimeout: 15000
      })

      if (response.responseCode < 200 || response.responseCode >= 300) {
        let detail = ''
        try {
          const errBody = JSON.parse(response.result as string) as Record<string, Object>
          const errField = errBody['error']
          if (errField !== null && errField !== undefined) {
            const errRec = errField as Record<string, Object>
            const msg = errRec['message']
            if (typeof msg === 'string') {
              detail = msg
            } else {
              const topMsg = errBody['message']
              detail = typeof topMsg === 'string' ? topMsg : (response.result as string)
            }
          } else {
            const topMsg = errBody['message']
            detail = typeof topMsg === 'string' ? topMsg : (response.result as string)
          }
        } catch (_) {
          detail = response.result as string
        }
        this.updateResult(id, {
          loading: false, error: `HTTP ${response.responseCode}: ${detail}`,
          isAvailable: false, balance: '—', currency: 'CNY',
          rawJson: response.result as string, queriedAt: Date.now()
        })
        return
      }

      const raw = response.result as string
      const data = JSON.parse(raw) as Record<string, Object>
      const isAvail = data['is_available']
      // DeepSeek 返回 { is_available, balance_infos: [{ currency, total_balance, granted_balance, topped_up_balance }] }
      const infosObj = data['balance_infos']
      let bal: string = '—'
      let cur: string = 'CNY'
      if (Array.isArray(infosObj)) {
        const infos = infosObj as Object[]
        if (infos.length > 0) {
          const first = infos[0] as Record<string, Object>
          const tb = first['total_balance']
          bal = tb !== null && tb !== undefined ? String(tb) : '—'
          const c = first['currency']
          cur = typeof c === 'string' && c !== '' ? c : 'CNY'
        }
      }
      this.updateResult(id, {
        loading: false,
        isAvailable: isAvail === true || isAvail === 'true',
        balance: bal,
        currency: cur,
        error: '',
        rawJson: raw,
        queriedAt: Date.now()
      })
    } catch (e) {
      this.updateResult(id, {
        loading: false, error: `请求异常: ${JSON.stringify(e)}`,
        isAvailable: false, balance: '—', currency: 'CNY',
        rawJson: '', queriedAt: Date.now()
      })
    } finally {
      httpRequest.destroy()
    }
  }

  private async queryAll(): Promise<void> {
    if (this.keyList.length === 0) {
      promptAction.showToast({ message: '请先添加 API Key' })
      return
    }
    const promises: Promise<void>[] = this.keyList.map((item: KeyItem) => this.queryOne(item.id))
    await Promise.all(promises)
    promptAction.showToast({ message: '全部查询完成' })
  }

  private updateResult(id: string, result: QueryResult): void {
    const rMap = new Map(this.results)
    rMap.set(id, result)
    this.results = rMap
  }

  private toggleKeyVisible(id: string): void {
    const kMap = new Map(this.showKeys)
    kMap.set(id, !(kMap.get(id) ?? false))
    this.showKeys = kMap
  }

  private maskKey(key: string): string {
    if (key.length <= 8) return '****'
    return key.substring(0, 4) + '****' + key.substring(key.length - 4)
  }

  private formatTime(ts: number): string {
    if (ts === 0) return '未查询'
    const d = new Date(ts)
    const h = d.getHours().toString().padStart(2, '0')
    const m = d.getMinutes().toString().padStart(2, '0')
    const s = d.getSeconds().toString().padStart(2, '0')
    return `${h}:${m}:${s}`
  }

  @Builder
  keyCardBuilder(item: KeyItem) {
    Column({ space: 12 }) {
      // 备注行 + 操作按钮
      Row() {
        Text(item.remark.length > 0 ? item.remark : '未设置备注')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(item.remark.length > 0 ? '#E8DFC8' : '#6B6280')
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })

        Button('备注')
          .fontSize(12)
          .fontColor('#D4AF37')
          .backgroundColor('#1D1926')
          .borderRadius(6)
          .height(30)
          .padding({ left: 10, right: 10 })
          .onClick(() => {
            this.editingId = item.id
            this.editingRemark = item.remark
            this.showEditDialog = true
          })

        Button('删除')
          .fontSize(12)
          .fontColor('#C25450')
          .backgroundColor('#2A1517')
          .borderRadius(6)
          .height(30)
          .padding({ left: 10, right: 10 })
          .margin({ left: 6 })
          .onClick(() => {
            this.deleteKey(item.id)
          })
      }
      .width('100%')

      // API Key 行
      Row({ space: 8 }) {
        Text(this.showKeys.get(item.id) ?? false ? item.apiKey : this.maskKey(item.apiKey))
          .fontSize(13)
          .fontColor('#8F8878')
          .layoutWeight(1)
          .copyOption(CopyOptions.LocalDevice)

        Button(this.showKeys.get(item.id) ?? false ? '隐藏' : '显示')
          .fontSize(12)
          .fontColor('#8F8878')
          .backgroundColor('#1D1926')
          .borderRadius(6)
          .height(28)
          .padding({ left: 8, right: 8 })
          .onClick(() => {
            this.toggleKeyVisible(item.id)
          })
      }
      .width('100%')

      Divider().color('#2A2435')

      // 查询结果
      if (this.results.has(item.id)) {
        Column({ space: 8 }) {
          if (this.results.get(item.id)!.loading) {
            Row() {
              LoadingProgress().width(20).height(20).color('#D4AF37')
              Text('查询中...')
                .fontSize(13)
                .fontColor('#8F8878')
                .margin({ left: 8 })
            }
            .width('100%')
          } else if (this.results.get(item.id)!.error.length > 0) {
            Text(this.results.get(item.id)!.error)
              .fontSize(13)
              .fontColor('#C25450')
              .lineHeight(18)
              .width('100%')
          } else if (this.results.get(item.id)!.queriedAt > 0) {
            // 余额 + 状态
            Row() {
              Column({ space: 2 }) {
                Text('余额')
                  .fontSize(12)
                  .fontColor('#8F8878')
                Text(`¥ ${this.results.get(item.id)!.balance}`)
                  .fontSize(22)
                  .fontWeight(FontWeight.Bold)
                  .fontColor('#D4AF37')
              }
              .alignItems(HorizontalAlign.Start)

              Blank()

              Column({ space: 2 }) {
                Text('状态')
                  .fontSize(12)
                  .fontColor('#8F8878')
                Row({ space: 4 }) {
                  Circle({ width: 8, height: 8 })
                    .fill(this.results.get(item.id)!.isAvailable ? '#22C55E' : '#C25450')
                  Text(this.results.get(item.id)!.isAvailable ? '可用' : '不可用')
                    .fontSize(13)
                    .fontColor(this.results.get(item.id)!.isAvailable ? '#22C55E' : '#C25450')
                    .fontWeight(FontWeight.Bold)
                }
              }
              .alignItems(HorizontalAlign.End)
            }
            .width('100%')

            Text(`查询时间: ${this.formatTime(this.results.get(item.id)!.queriedAt)}`)
              .fontSize(11)
              .fontColor('#6B6280')
              .width('100%')
          } else {
            Text('尚未查询')
              .fontSize(13)
              .fontColor('#6B6280')
          }
        }
        .width('100%')
      }

      // 查询按钮
      Button('查询余额')
        .width('100%')
        .height(38)
        .fontSize(14)
        .fontColor('#0D0B10')
        .backgroundColor('#D4AF37')
        .borderRadius(10)
        .enabled(!(this.results.get(item.id)?.loading ?? false))
        .onClick(() => {
          this.queryOne(item.id)
        })
    }
    .width('100%')
    .padding(16)
    .backgroundColor('#16131C')
    .borderRadius(14)
  }

  build() {
    Stack() {
      Column() {
        // 标题栏
        Row() {
          Text('DeepSeek 余额查询')
            .fontSize(22)
            .fontWeight(FontWeight.Bold)
            .fontColor('#E8DFC8')
            .layoutWeight(1)

          if (this.keyList.length > 0) {
            Button('全部查询')
              .fontSize(13)
              .fontColor('#D4AF37')
              .backgroundColor('#1D1926')
              .borderRadius(8)
              .height(34)
              .padding({ left: 12, right: 12 })
              .onClick(() => {
                this.queryAll()
              })
          }
        }
        .width('100%')
        .height(56)
        .padding({ left: 20, right: 20 })
        .alignItems(VerticalAlign.Center)

        Scroll() {
          Column({ space: 14 }) {
            // Key 列表
            if (this.keyList.length > 0) {
              ForEach(this.keyList, (item: KeyItem) => {
                this.keyCardBuilder(item)
              }, (item: KeyItem) => item.id)
            } else {
              Column({ space: 8 }) {
                Text('暂无 API Key')
                  .fontSize(15)
                  .fontColor('#6B6280')
                Text('点击右下角 + 添加 API Key')
                  .fontSize(13)
                  .fontColor('#6B6280')
              }
              .width('100%')
              .padding(40)
              .backgroundColor('#16131C')
              .borderRadius(14)
              .alignItems(HorizontalAlign.Center)
            }

            // 说明
            Column({ space: 6 }) {
              Text('说明')
                .fontSize(13)
                .fontWeight(FontWeight.Bold)
                .fontColor('#8F8878')
              Text('• API Key 仅保存在本地，不会上传第三方\n• 接口: GET https://api.deepseek.com/user\n• 余额单位为 CNY（人民币）')
                .fontSize(12)
                .fontColor('#6B6280')
                .lineHeight(18)
            }
            .width('100%')
            .padding(16)
            .backgroundColor('#16131C')
            .borderRadius(14)
            .alignItems(HorizontalAlign.Start)
          }
          .width('100%')
          .padding({ left: 16, right: 16, bottom: 80 })
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)
      }
      .width('100%')
      .height('100%')
      .backgroundColor('#0D0B10')

      // 添加按钮 (FAB)
      Button('+')
        .fontSize(28)
        .fontColor('#0D0B10')
        .backgroundColor('#D4AF37')
        .width(56)
        .height(56)
        .borderRadius(28)
        .shadow({ radius: 12, color: 'rgba(212,175,55,0.4)', offsetY: 4 })
        .position({ right: 20, bottom: 20 })
        .onClick(() => {
          this.newKey = ''
          this.newRemark = ''
          this.showAddDialog = true
        })

      // 添加对话框
      if (this.showAddDialog) {
        Column() {
          Column({ space: 16 }) {
            Text('添加 API Key')
              .fontSize(18)
              .fontWeight(FontWeight.Bold)
              .fontColor('#E8DFC8')

            Column({ space: 6 }) {
              Text('备注 (可选)')
                .fontSize(13)
                .fontColor('#8F8878')
              TextInput({ text: this.newRemark, placeholder: '如: 工作账号' })
                .fontSize(14)
                .fontColor('#E8DFC8')
                .backgroundColor('#1D1926')
                .borderRadius(10)
                .height(44)
                .onChange((val: string) => {
                  this.newRemark = val
                })
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)

            Column({ space: 6 }) {
              Text('API Key')
                .fontSize(13)
                .fontColor('#8F8878')
              TextInput({ text: this.newKey, placeholder: 'sk-xxxxxxxxxxxxxxxx' })
                .type(InputType.Password)
                .fontSize(14)
                .fontColor('#E8DFC8')
                .backgroundColor('#1D1926')
                .borderRadius(10)
                .height(44)
                .onChange((val: string) => {
                  this.newKey = val
                })
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)

            Row({ space: 12 }) {
              Button('取消')
                .layoutWeight(1)
                .height(42)
                .fontSize(15)
                .fontColor('#8F8878')
                .backgroundColor('#1D1926')
                .borderRadius(10)
                .onClick(() => {
                  this.showAddDialog = false
                  this.newKey = ''
                  this.newRemark = ''
                })

              Button('添加')
                .layoutWeight(1)
                .height(42)
                .fontSize(15)
                .fontColor('#0D0B10')
                .backgroundColor('#D4AF37')
                .borderRadius(10)
                .onClick(() => {
                  this.addKey()
                })
            }
            .width('100%')
          }
          .width('88%')
          .padding(24)
          .backgroundColor('#16131C')
          .borderRadius(18)
        }
        .width('100%')
        .height('100%')
        .backgroundColor('rgba(0,0,0,0.6)')
        .justifyContent(FlexAlign.Center)
      }

      // 编辑备注对话框
      if (this.showEditDialog) {
        Column() {
          Column({ space: 16 }) {
            Text('编辑备注')
              .fontSize(18)
              .fontWeight(FontWeight.Bold)
              .fontColor('#E8DFC8')

            Column({ space: 6 }) {
              Text('备注')
                .fontSize(13)
                .fontColor('#8F8878')
              TextInput({ text: this.editingRemark, placeholder: '输入备注信息' })
                .fontSize(14)
                .fontColor('#E8DFC8')
                .backgroundColor('#1D1926')
                .borderRadius(10)
                .height(44)
                .onChange((val: string) => {
                  this.editingRemark = val
                })
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)

            Row({ space: 12 }) {
              Button('取消')
                .layoutWeight(1)
                .height(42)
                .fontSize(15)
                .fontColor('#8F8878')
                .backgroundColor('#1D1926')
                .borderRadius(10)
                .onClick(() => {
                  this.showEditDialog = false
                  this.editingId = ''
                  this.editingRemark = ''
                })

              Button('保存')
                .layoutWeight(1)
                .height(42)
                .fontSize(15)
                .fontColor('#0D0B10')
                .backgroundColor('#D4AF37')
                .borderRadius(10)
                .onClick(() => {
                  this.saveRemark()
                })
            }
            .width('100%')
          }
          .width('88%')
          .padding(24)
          .backgroundColor('#16131C')
          .borderRadius(18)
        }
        .width('100%')
        .height('100%')
        .backgroundColor('rgba(0,0,0,0.6)')
        .justifyContent(FlexAlign.Center)
      }
    }
    .width('100%')
    .height('100%')
  }
}
