import { DetectedPerson } from '../utils/DetectionTypes';

/**
 * 人形检测叠加框。坐标两步映射:检测帧 → 归一化 [0,1] → 预览 Surface(含 contain 对齐)。
 * hitTestBehavior(None) 确保不挡预览手势。spec §9.3/§9.4。
 */
@Component
export struct DetectionOverlay {
  @Prop persons: DetectedPerson[] = [];
  @Prop detectionFrameSize: { width: number; height: number } = { width: 0, height: 0 };
  @Prop previewSize: { width: number; height: number } = { width: 0, height: 0 };
  @Prop accentColor: ResourceColor = Color.Red;
  @Prop boxStrokeWidth: number = 3;
  @Prop cornerRadius: number = 2;

  build() {
    Stack() {
      ForEach(this.persons, (p: DetectedPerson, idx: number) => {
        this.PersonBox(p)
      }, (p: DetectedPerson, idx: number) => idx.toString())
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.None)
  }

  @Builder PersonBox(p: DetectedPerson) {
    // 坐标计算抽到独立方法(@Builder 内局部变量支持有限,用方法返回结构更稳)
    Stack() {}
      .width(this.computeBoxRect(p)?.w ?? 0)
      .height(this.computeBoxRect(p)?.h ?? 0)
      .position({
        x: this.computeBoxRect(p)?.x ?? 0,
        y: this.computeBoxRect(p)?.y ?? 0,
      })
      .border({ width: this.boxStrokeWidth, color: this.accentColor, radius: this.cornerRadius })
  }

  /**
   * 计算单个检测框在预览 Surface 上的绝对位置(含 contain 对齐)。
   * 返回 null 表示尺寸未就绪,不渲染。spec §9.4 两步映射。
   */
  private computeBoxRect(p: DetectedPerson): { x: number; y: number; w: number; h: number } | null {
    const dW = this.detectionFrameSize.width;
    const dH = this.detectionFrameSize.height;
    const W = this.previewSize.width;
    const H = this.previewSize.height;
    if (W <= 0 || H <= 0 || dW <= 0 || dH <= 0) return null;

    // 步骤1:检测帧 → 归一化
    const nx = p.bounds.left / dW;
    const ny = p.bounds.top / dH;
    const nw = p.bounds.width / dW;
    const nh = p.bounds.height / dH;

    // 步骤2:归一化 → 预览 Surface(contain 对齐)
    const videoAspect = dW / dH;
    const surfaceAspect = W / H;
    let dispW: number, dispH: number, offsetX: number, offsetY: number;
    if (videoAspect > surfaceAspect) {
      dispW = W;        dispH = W / videoAspect;
      offsetX = 0;      offsetY = (H - dispH) / 2;
    } else {
      dispW = H * videoAspect;  dispH = H;
      offsetX = (W - dispW) / 2; offsetY = 0;
    }
    return {
      x: offsetX + nx * dispW,
      y: offsetY + ny * dispH,
      w: nw * dispW,
      h: nh * dispH,
    };
  }
}
