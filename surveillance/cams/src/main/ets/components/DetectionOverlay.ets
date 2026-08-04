import { DetectedPerson, FrameSize, BoxRect } from '../utils/DetectionTypes';
import { mapBoxToSurface } from '../utils/BoxMapping';

/**
 * 人形检测叠加框。坐标映射:检测帧(传感器朝向)→ 显示朝向(旋转+镜像)→ 归一化 → 预览
 * Surface(含 contain 对齐)。rotationCW/mirrored 由页面按 cameraOrientation/全屏/前后摄计算传入。
 * hitTestBehavior(None) 确保不挡预览手势。spec §9.3/§9.4。
 */
@Component
export struct DetectionOverlay {
  @Prop persons: DetectedPerson[] = [];
  @Prop detectionFrameSize: FrameSize = { width: 0, height: 0 };
  @Prop previewSize: FrameSize = { width: 0, height: 0 };
  @Prop accentColor: ResourceColor = Color.Red;
  @Prop boxStrokeWidth: number = 3;
  @Prop cornerRadius: number = 2;
  /** 传感器帧 → 当前显示朝向的顺时针旋转(0/90/180/270)。默认 0(不旋转)。 */
  @Prop rotationCW: number = 0;
  /** 前摄预览为镜像显示时传 true,检测框需水平翻转。默认 false。 */
  @Prop mirrored: boolean = false;

  build() {
    Stack() {
      ForEach(this.persons, (p: DetectedPerson, idx: number) => {
        // ForEach 回调体内只允许 UI 组件语法,不能写 const/if 语句;
        // 坐标计算与判空下放到 @Builder PersonBox 内部(Builder 内允许 if)。
        this.PersonBox(this.computeBoxRect(p))
      }, (p: DetectedPerson, idx: number) => idx.toString())
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.None)
  }

  @Builder PersonBox(rect: BoxRect | null) {
    if (rect) {
      Stack() {}
        .width(rect.w)
        .height(rect.h)
        .position({ x: rect.x, y: rect.y })
        .border({ width: this.boxStrokeWidth, color: this.accentColor, radius: this.cornerRadius })
    }
  }

  /**
   * 计算单个检测框在预览 Surface 上的绝对位置(含旋转/镜像/contain 对齐)。
   * 返回 null 表示尺寸未就绪,不渲染。spec §9.4 两步映射 + v2 坐标系变换。
   * 委托纯函数 mapBoxToSurface,便于复用与单测。
   */
  private computeBoxRect(p: DetectedPerson): BoxRect | null {
    return mapBoxToSurface(p.bounds, this.detectionFrameSize, this.previewSize,
      this.rotationCW, this.mirrored);
  }
}
