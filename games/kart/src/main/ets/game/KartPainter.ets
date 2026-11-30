/**
 * 卡丁车绘制器(后上方追尾视角)
 *
 * - 部件用简化 3D 坐标定义：X 横向(右正)、Y 离地高度、Z 纵深(0=车尾, 1=车头)，
 *   经俯角、透视、偏航、侧倾、点头投影到屏幕，转向/侧倾时形体保持一致；
 * - 分材质着色：车漆/橡胶/塑料/金属/布料 = 底色 + 按包围盒映射的光照叠加层
 *   (天空反射、地平线反射线、菲涅尔边缘、高光)，贴花画在光照层之下，避免"贴纸感"；
 * - 轮胎按圆柱投影绘制 V 形胎面花纹，随车速滚动并带运动模糊；转向/偏航时露出侧壁与旋转辐条。
 */

const TWO_PI: number = Math.PI * 2;
const HALF_PI: number = Math.PI / 2;

const KART_LEN: number = 125;   // 车长(与横向同单位)，决定俯视纵深与偏航横移量
const PERSP: number = 0.15;     // 车头相对车尾的透视缩小比例
const ROLL_PIVOT: number = 8;   // 车身侧倾转轴高度

const REAR_X: number = 49;
const REAR_R: number = 17;
const REAR_HW: number = 11;
const REAR_Z: number = 0.14;
const FRONT_X: number = 45;
const FRONT_R: number = 13;
const FRONT_HW: number = 7.5;
const FRONT_Z: number = 0.86;

const REAR_GROOVES: number = 14;
const FRONT_GROOVES: number = 12;
const GROOVE_HALF: number = 0.075; // 花纹槽半宽(弧度)
const CHEVRON: number = 0.17;      // V 形花纹尖角的超前量(弧度)

const SUIT: string = '#232a36';
const SUIT_LIGHT: string = '#3b465d';
const TRIM: string = '#1b1e24';

/** 车轮视觉角速度(rad/s)与单帧步进上限：步进小于花纹间距一半，避免"车轮倒转"错觉 */
export const WHEEL_SPIN_RATE: number = 11;
export const WHEEL_SPIN_MAX_STEP: number = 0.19;

function clamp01(v: number): number {
  return v < 0 ? 0 : (v > 1 ? 1 : v);
}

function wrapPi(a: number): number {
  return a - TWO_PI * Math.floor((a + Math.PI) / TWO_PI);
}

function hexToRgb(hex: string): number[] {
  const v: number = parseInt(hex.slice(1, 7), 16);
  return [(v >> 16) & 255, (v >> 8) & 255, v & 255];
}

function toHex2(v: number): string {
  const n: number = Math.max(0, Math.min(255, Math.round(v)));
  return n.toString(16).padStart(2, '0');
}

/** 两个 #rrggbb 颜色线性混合 */
export function mixHex(a: string, b: string, t: number): string {
  const ca: number[] = hexToRgb(a);
  const cb: number[] = hexToRgb(b);
  return `#${toHex2(ca[0] + (cb[0] - ca[0]) * t)}${toHex2(ca[1] + (cb[1] - ca[1]) * t)}${toHex2(ca[2] + (cb[2] - ca[2]) * t)}`;
}

export function rgba(hex: string, a: number): string {
  const c: number[] = hexToRgb(hex);
  return `rgba(${c[0]},${c[1]},${c[2]},${a})`;
}

function linear(ctx: CanvasRenderingContext2D, x0: number, y0: number, x1: number, y1: number,
                stops: number[], colors: string[]): CanvasGradient {
  const g: CanvasGradient = ctx.createLinearGradient(x0, y0, x1, y1);
  for (let i = 0; i < stops.length; i++) {
    g.addColorStop(stops[i], colors[i]);
  }
  return g;
}

function radial(ctx: CanvasRenderingContext2D, x0: number, y0: number, r0: number,
                x1: number, y1: number, r1: number, stops: number[], colors: string[]): CanvasGradient {
  const g: CanvasGradient = ctx.createRadialGradient(x0, y0, r0, x1, y1, r1);
  for (let i = 0; i < stops.length; i++) {
    g.addColorStop(stops[i], colors[i]);
  }
  return g;
}

/** 每帧传入的车辆姿态(仅影响画面) */
export class KartPose {
  spin: number = 0;        // 车轮累计转角
  spinStep: number = 0;    // 本帧转过的角度(运动模糊)
  steer: number = 0;       // 前轮转角，右为正
  yaw: number = 0;         // 车头相对视线的偏航，右为正(可见右侧车身)
  roll: number = 0;        // 车身侧倾，右转为正(车身向左外倾)
  pitch: number = 0;       // -1..1，加速后蹲为正，刹车点头为负
  bodyDY: number = 0;      // 车身相对车轮的上下抖动
  viewPitch: number = 0.3; // 观察俯角
  brake: number = 0;       // 刹车灯 0..1
  throttle: number = 0;    // 油门 0..1(尾焰)
  flicker: number = 0.5;   // 尾焰闪烁 0..1
  lean: number = 0;        // 车手头部倾斜 -1..1
}

class KartPalette {
  body: string;
  light: string;
  shade: string;
  side: string;
  deep: string;
  stripe: string;
  rim: string;
  rimDark: string;

  constructor(color: string, player: boolean) {
    this.body = color;
    this.light = mixHex(color, '#ffffff', 0.2);
    this.shade = mixHex(color, '#000000', 0.16);
    this.side = mixHex(color, '#000000', 0.32);
    this.deep = mixHex(color, '#000000', 0.55);
    this.stripe = '#f3f5f8';
    this.rim = player ? '#e2b45a' : '#c5cbd3';
    this.rimDark = player ? '#6e4a14' : '#555d68';
  }
}

/**
 * 光照叠加层渐变，全部定义在单位包围盒(0..1)内，绘制时缩放到部件包围盒，
 * 因此与车辆大小、位置、姿态无关，可长期缓存。
 */
class KartFx {
  shadow: CanvasGradient;
  topPaint: CanvasGradient;
  rearPaint: CanvasGradient;
  sphere: CanvasGradient;
  sphereHorizon: CanvasGradient;
  tireV: CanvasGradient;
  tireH: CanvasGradient;
  fabricH: CanvasGradient;
  fabricV: CanvasGradient;
  plastic: CanvasGradient;
  metal: CanvasGradient;
  glowRed: CanvasGradient;
  flame: CanvasGradient;

  constructor(ctx: CanvasRenderingContext2D, sky: string) {
    this.shadow = radial(ctx, 0, 0, 0, 0, 0, 1, [0, 0.55, 1],
      ['rgba(0,0,0,0.42)', 'rgba(0,0,0,0.24)', 'rgba(0,0,0,0)']);
    // 朝上的车漆：远端掠射角反射天空(菲涅尔)，近端回到本色
    this.topPaint = linear(ctx, 0, 0, 0, 1, [0, 0.3, 0.65, 1],
      [rgba(sky, 0.6), 'rgba(255,255,255,0.16)', 'rgba(255,255,255,0)', 'rgba(0,0,0,0.12)']);
    // 朝后的车漆：上半反射天空、下半反射地面，中间一道清晰的地平线反射
    this.rearPaint = linear(ctx, 0, 0, 0, 1, [0, 0.36, 0.43, 0.47, 1],
      ['rgba(255,255,255,0.34)', rgba(sky, 0.12), 'rgba(255,255,255,0.04)', 'rgba(0,0,0,0.28)', 'rgba(0,0,0,0.52)']);
    // 头盔：球面明暗(光源右上方) + 地平线反射
    this.sphere = radial(ctx, 0.68, 0.24, 0.02, 0.5, 0.5, 0.72, [0, 0.16, 0.46, 0.8, 1],
      ['rgba(255,255,255,0.7)', 'rgba(255,255,255,0.24)', 'rgba(255,255,255,0)', 'rgba(0,0,0,0.24)', 'rgba(0,0,0,0.56)']);
    this.sphereHorizon = linear(ctx, 0, 0, 0, 1, [0, 0.5, 0.56, 1],
      [rgba(sky, 0.28), 'rgba(255,255,255,0.04)', 'rgba(0,0,0,0.2)', 'rgba(0,0,0,0.34)']);
    // 橡胶：顶部受光、底部背光，两侧胎肩圆角变暗
    this.tireV = linear(ctx, 0, 0, 0, 1, [0, 0.16, 0.45, 1],
      ['rgba(255,255,255,0.2)', 'rgba(255,255,255,0.07)', 'rgba(0,0,0,0)', 'rgba(0,0,0,0.48)']);
    this.tireH = linear(ctx, 0, 0, 1, 0, [0, 0.2, 0.8, 1],
      ['rgba(0,0,0,0.6)', 'rgba(0,0,0,0)', 'rgba(0,0,0,0)', 'rgba(0,0,0,0.6)']);
    // 布料：圆柱形躯干明暗，肩部受天光、腰部被座椅遮挡
    this.fabricH = linear(ctx, 0, 0, 1, 0, [0, 0.28, 0.58, 1],
      ['rgba(0,0,0,0.45)', 'rgba(0,0,0,0.04)', 'rgba(255,255,255,0.07)', 'rgba(0,0,0,0.45)']);
    this.fabricV = linear(ctx, 0, 0, 0, 1, [0, 0.3, 1],
      ['rgba(255,255,255,0.16)', 'rgba(255,255,255,0)', 'rgba(0,0,0,0.45)']);
    // 硬塑料/碳纤维：顶边一道窄高光
    this.plastic = linear(ctx, 0, 0, 0, 1, [0, 0.1, 0.6, 1],
      ['rgba(255,255,255,0.24)', 'rgba(255,255,255,0.05)', 'rgba(0,0,0,0.05)', 'rgba(0,0,0,0.36)']);
    // 金属：高反差的环境反射带
    this.metal = linear(ctx, 0, 0, 0, 1, [0, 0.35, 0.5, 0.56, 1],
      ['rgba(255,255,255,0.75)', 'rgba(255,255,255,0.1)', 'rgba(0,0,0,0.35)', 'rgba(255,255,255,0.4)', 'rgba(0,0,0,0.4)']);
    this.glowRed = radial(ctx, 0, 0, 0, 0, 0, 1, [0, 0.3, 1],
      ['rgba(255,90,70,0.95)', 'rgba(255,40,40,0.45)', 'rgba(255,0,0,0)']);
    this.flame = radial(ctx, 0, -0.35, 0, 0, 0, 1, [0, 0.18, 0.42, 0.75, 1],
      ['rgba(255,255,255,1)', 'rgba(150,210,255,0.95)', 'rgba(255,170,60,0.75)', 'rgba(255,90,20,0.3)', 'rgba(255,60,0,0)']);
  }
}

export class KartPainter {
  private palettes: Map<string, KartPalette> = new Map<string, KartPalette>();
  private fx: KartFx | null = null;
  private fxSky: string = '';
  private sky: string = '#bfe8ff';

  // 由当前姿态派生的投影参数
  private cosP: number = 0.95;
  private lenY: number = 38;
  private yawK: number = 0;
  private roll: number = 0;
  private pitchK: number = 0;
  private bodyDY: number = 0;

  // 当前路径包围盒 / 暂存的部件包围盒
  private bx0: number = 0;
  private by0: number = 0;
  private bx1: number = 0;
  private by1: number = 0;
  private kx: number = 0;
  private ky: number = 0;
  private kw: number = 1;
  private kh: number = 1;

  /** 设置环境色(用于车漆、头盔的天空反射) */
  setEnvironment(sky: string): void {
    this.sky = sky;
  }

  /**
   * 绘制一辆卡丁车。
   * @param x,y   后轮着地点的屏幕坐标
   * @param halfW 车身标称半宽(屏幕单位)，后轮外缘约为 1.2 倍
   * @param clipY 低于该屏幕 y 的部分被裁掉(坡顶遮挡)
   */
  draw(ctx: CanvasRenderingContext2D, x: number, y: number, halfW: number, color: string,
       player: boolean, pose: KartPose, clipY: number, screenW: number): void {
    const s: number = halfW / 50;
    if (s < 0.03) {
      return;
    }
    // 细节分级：近处全细节，中距离去掉叠加层/花纹(省掉 clip)，远处只画轮廓
    const lod: number = (player || s >= 0.6) ? 2 : (s >= 0.2 ? 1 : 0);
    const pal: KartPalette = this.palette(color, player);
    const fx: KartFx = this.ensureFx(ctx);

    this.cosP = Math.cos(pose.viewPitch);
    this.lenY = KART_LEN * Math.sin(pose.viewPitch);
    this.yawK = Math.sin(pose.yaw) * KART_LEN;
    this.roll = pose.roll;
    this.pitchK = pose.pitch * 2.4;
    this.bodyDY = pose.bodyDY;
    const base: number = this.wy(REAR_R, REAR_Z) + REAR_R * this.pz(REAR_Z);

    ctx.save();
    ctx.beginPath();
    ctx.rect(-10000, -10000, 20000 + screenW, 10000 + clipY);
    ctx.clip();
    ctx.translate(x, y);
    ctx.scale(s, s);
    ctx.translate(0, -base);
    ctx.lineJoin = 'round';
    ctx.lineCap = 'round';

    if (lod === 0) {
      this.drawTiny(ctx, pal);
      ctx.restore();
      return;
    }

    this.drawShadow(ctx, fx);
    const thF: number = pose.steer + pose.yaw;
    this.drawWheel(ctx, fx, pal, -FRONT_X, FRONT_R, FRONT_Z, FRONT_HW, thF + 0.06, pose, FRONT_GROOVES, lod);
    this.drawWheel(ctx, fx, pal, FRONT_X, FRONT_R, FRONT_Z, FRONT_HW, thF - 0.06, pose, FRONT_GROOVES, lod);
    this.drawNose(ctx, fx, pal, lod);
    this.drawPod(ctx, fx, pal, -1, lod);
    this.drawPod(ctx, fx, pal, 1, lod);
    this.drawDriver(ctx, fx, pal, pose, lod);
    this.drawSeat(ctx, fx, lod);
    this.drawAxle(ctx, fx, lod);
    this.drawDeck(ctx, fx, pal, lod);
    this.drawBumper(ctx, fx, lod);
    this.drawExhaust(ctx, fx, lod);
    this.drawWheel(ctx, fx, pal, -REAR_X, REAR_R, REAR_Z, REAR_HW, pose.yaw + 0.07, pose, REAR_GROOVES, lod);
    this.drawWheel(ctx, fx, pal, REAR_X, REAR_R, REAR_Z, REAR_HW, pose.yaw - 0.07, pose, REAR_GROOVES, lod);
    this.drawLights(ctx, fx, pose, lod);
    ctx.restore();
  }

  private palette(color: string, player: boolean): KartPalette {
    const key: string = player ? `P${color}` : color;
    let pal: KartPalette | undefined = this.palettes.get(key);
    if (pal === undefined) {
      pal = new KartPalette(color, player);
      this.palettes.set(key, pal);
    }
    return pal;
  }

  private ensureFx(ctx: CanvasRenderingContext2D): KartFx {
    let fx: KartFx | null = this.fx;
    if (fx === null || this.fxSky !== this.sky) {
      fx = new KartFx(ctx, this.sky);
      this.fx = fx;
      this.fxSky = this.sky;
    }
    return fx;
  }

  // ---------------- 投影 ----------------

  private pz(z: number): number {
    return 1 - PERSP * z;
  }

  /** 非簧载部件(车轮)：不受侧倾、点头、车身抖动影响 */
  private wx(x: number, z: number): number {
    return x * this.pz(z) + this.yawK * z;
  }

  private wy(y: number, z: number): number {
    return -y * this.cosP * this.pz(z) - z * this.lenY;
  }

  /** 簧载部件(车身、车手) */
  private bx(x: number, y: number, z: number): number {
    return (x - (y - ROLL_PIVOT) * this.roll) * this.pz(z) + this.yawK * z;
  }

  private by(x: number, y: number, z: number): number {
    return -(y + x * this.roll) * this.cosP * this.pz(z) - z * this.lenY +
      this.bodyDY + this.pitchK * (0.5 - z);
  }

  // ---------------- 路径工具 ----------------

  private begin(ctx: CanvasRenderingContext2D): void {
    ctx.beginPath();
    this.bx0 = 1e6;
    this.by0 = 1e6;
    this.bx1 = -1e6;
    this.by1 = -1e6;
  }

  private track(px: number, py: number): void {
    this.bx0 = Math.min(this.bx0, px);
    this.bx1 = Math.max(this.bx1, px);
    this.by0 = Math.min(this.by0, py);
    this.by1 = Math.max(this.by1, py);
  }

  private mv(ctx: CanvasRenderingContext2D, x: number, y: number, z: number): void {
    const px: number = this.bx(x, y, z);
    const py: number = this.by(x, y, z);
    this.track(px, py);
    ctx.moveTo(px, py);
  }

  private ln(ctx: CanvasRenderingContext2D, x: number, y: number, z: number): void {
    const px: number = this.bx(x, y, z);
    const py: number = this.by(x, y, z);
    this.track(px, py);
    ctx.lineTo(px, py);
  }

  private qd(ctx: CanvasRenderingContext2D, cx: number, cy: number, cz: number,
             x: number, y: number, z: number): void {
    const qx: number = this.bx(cx, cy, cz);
    const qy: number = this.by(cx, cy, cz);
    const px: number = this.bx(x, y, z);
    const py: number = this.by(x, y, z);
    this.track(qx, qy);
    this.track(px, py);
    ctx.quadraticCurveTo(qx, qy, px, py);
  }

  /** 车身坐标下的四边形贴花(不计入包围盒) */
  private quad(ctx: CanvasRenderingContext2D, x1: number, y1: number, z1: number, x2: number, y2: number,
               z2: number, x3: number, y3: number, z3: number, x4: number, y4: number, z4: number): void {
    ctx.beginPath();
    ctx.moveTo(this.bx(x1, y1, z1), this.by(x1, y1, z1));
    ctx.lineTo(this.bx(x2, y2, z2), this.by(x2, y2, z2));
    ctx.lineTo(this.bx(x3, y3, z3), this.by(x3, y3, z3));
    ctx.lineTo(this.bx(x4, y4, z4), this.by(x4, y4, z4));
    ctx.closePath();
    ctx.fill();
  }

  private edge(ctx: CanvasRenderingContext2D, color: string, width: number, x1: number, y1: number, z1: number,
               x2: number, y2: number, z2: number): void {
    ctx.strokeStyle = color;
    ctx.lineWidth = width;
    ctx.beginPath();
    ctx.moveTo(this.bx(x1, y1, z1), this.by(x1, y1, z1));
    ctx.lineTo(this.bx(x2, y2, z2), this.by(x2, y2, z2));
    ctx.stroke();
  }

  private keep(): void {
    this.kx = this.bx0;
    this.ky = this.by0;
    this.kw = Math.max(0.01, this.bx1 - this.bx0);
    this.kh = Math.max(0.01, this.by1 - this.by0);
  }

  private keepBox(x: number, y: number, w: number, h: number): void {
    this.kx = x;
    this.ky = y;
    this.kw = Math.max(0.01, w);
    this.kh = Math.max(0.01, h);
  }

  /** 把单位包围盒渐变铺满暂存的部件包围盒(调用前应已 clip 到部件形状) */
  private overlay(ctx: CanvasRenderingContext2D, g: CanvasGradient): void {
    ctx.save();
    ctx.translate(this.kx, this.ky);
    ctx.scale(this.kw, this.kh);
    ctx.fillStyle = g;
    ctx.fillRect(0, 0, 1, 1);
    ctx.restore();
  }

  /** 以当前路径为部件：底色 + 光照叠加层(仅高细节) */
  private shade(ctx: CanvasRenderingContext2D, base: string, g: CanvasGradient, lod: number): void {
    this.keep();
    ctx.fillStyle = base;
    ctx.fill();
    if (lod < 2) {
      return;
    }
    ctx.save();
    ctx.clip();
    this.overlay(ctx, g);
    ctx.restore();
  }

  // ---------------- 部件 ----------------

  private drawTiny(ctx: CanvasRenderingContext2D, pal: KartPalette): void {
    ctx.fillStyle = 'rgba(0,0,0,0.3)';
    ctx.beginPath();
    ctx.ellipse(0, this.wy(0, 0.4), 62, Math.max(4, this.lenY * 0.5), 0, 0, TWO_PI);
    ctx.fill();
    ctx.fillStyle = pal.body;
    const top: number = this.wy(26, 0.2);
    ctx.fillRect(-36, top, 72, this.wy(4, 0.05) - top);
    ctx.beginPath();
    ctx.arc(0, this.wy(55, 0.38), 12, 0, TWO_PI);
    ctx.fill();
    ctx.fillStyle = '#16171b';
    const tt: number = this.wy(REAR_R * 2, REAR_Z);
    const tb: number = this.wy(0, REAR_Z) + 1;
    ctx.fillRect(-60, tt, 22, tb - tt);
    ctx.fillRect(38, tt, 22, tb - tt);
  }

  private drawShadow(ctx: CanvasRenderingContext2D, fx: KartFx): void {
    // 阳光在前方，阴影略向镜头方向投出
    ctx.save();
    ctx.translate(this.wx(0, 0.42), this.wy(0, 0.42) + 4);
    ctx.scale(68, Math.max(6, this.lenY * 0.62 + 7));
    ctx.fillStyle = fx.shadow;
    ctx.beginPath();
    ctx.arc(0, 0, 1, 0, TWO_PI);
    ctx.fill();
    ctx.restore();
    // 轮胎接地处的紧贴阴影(AO)
    ctx.fillStyle = 'rgba(0,0,0,0.5)';
    this.groundBlob(ctx, -REAR_X, REAR_Z, 13.5, 3.4);
    this.groundBlob(ctx, REAR_X, REAR_Z, 13.5, 3.4);
    this.groundBlob(ctx, -FRONT_X, FRONT_Z, 9, 2.4);
    this.groundBlob(ctx, FRONT_X, FRONT_Z, 9, 2.4);
  }

  private groundBlob(ctx: CanvasRenderingContext2D, x: number, z: number, rx: number, ry: number): void {
    const p: number = this.pz(z);
    ctx.beginPath();
    ctx.ellipse(this.wx(x, z), this.wy(0, z) + 0.8, rx * p, ry * p, 0, 0, TWO_PI);
    ctx.fill();
  }

  /**
   * 车轮：圆柱体从后方看是"胎面 + 可见侧壁"。
   * theta 为车轮相对视线的转角(右正)，决定侧壁露出多少；花纹按圆柱投影随 spin 滚动。
   */
  private drawWheel(ctx: CanvasRenderingContext2D, fx: KartFx, pal: KartPalette, wxPos: number, radius: number,
                    z: number, halfTread: number, theta: number, pose: KartPose, grooves: number, lod: number): void {
    const p: number = this.pz(z);
    const cx: number = this.wx(wxPos, z);
    const cy: number = this.wy(radius, z);
    const r: number = radius * p;
    const hw: number = halfTread * p;
    const sinT: number = Math.sin(theta);
    const half: number = hw * Math.abs(Math.cos(theta));
    const ex: number = r * Math.abs(sinT);
    const corner: number = Math.min(hw * 0.6, r * 0.42);
    const e: number = Math.max(ex, corner);
    const ry: number = corner + (r - corner) * clamp01(ex / (r * 0.5));
    const xl: number = cx - half;
    const xr: number = cx + half;

    ctx.beginPath();
    this.tirePath(ctx, xl, xr, cy, r, e, ry);
    ctx.fillStyle = '#25262b';
    ctx.fill();
    if (lod >= 2) {
      ctx.save();
      ctx.clip();
      this.drawTread(ctx, cx, cy, r, xl, xr, sinT, pose, grooves);
      this.keepBox(xl - e, cy - r, xr - xl + e * 2, r * 2);
      this.overlay(ctx, fx.tireV);
      this.overlay(ctx, fx.tireH);
      ctx.restore();
    }
    if (ex > 0.4) {
      this.drawSidewall(ctx, fx, pal, sinT > 0 ? xr : xl, cy, r, r * sinT, pose, lod);
    }
  }

  private tirePath(ctx: CanvasRenderingContext2D, xl: number, xr: number, cy: number, r: number,
                   e: number, ry: number): void {
    ctx.moveTo(xl, cy - r);
    ctx.lineTo(xr, cy - r);
    ctx.ellipse(xr, cy - r + ry, e, ry, 0, -HALF_PI, 0, false);
    ctx.lineTo(xr + e, cy + r - ry);
    ctx.ellipse(xr, cy + r - ry, e, ry, 0, 0, HALF_PI, false);
    ctx.lineTo(xl, cy + r);
    ctx.ellipse(xl, cy + r - ry, e, ry, 0, HALF_PI, Math.PI, false);
    ctx.lineTo(xl - e, cy - r + ry);
    ctx.ellipse(xl, cy - r + ry, e, ry, 0, Math.PI, Math.PI * 1.5, false);
    ctx.closePath();
  }

  /**
   * V 形胎面花纹。花纹在轮面上的角度 a(相对视线)投影为 y = cy - r*sin(a)，
   * 靠近上下边缘时自然被压缩，呈现圆柱滚动感；高速时把花纹沿运动方向拉长并降低对比度。
   */
  private drawTread(ctx: CanvasRenderingContext2D, cx: number, cy: number, r: number, xl: number, xr: number,
                    sinT: number, pose: KartPose, grooves: number): void {
    const vp: number = pose.viewPitch;
    const spacing: number = TWO_PI / grooves;
    // 拖影不超过半个花纹间距，且保留一半以上对比度：高速时仍能看清花纹在滚动
    const blur: number = Math.min(pose.spinStep * 0.8, spacing * 0.5);
    const k: number = Math.max(0.58, (GROOVE_HALF * 2) / (GROOVE_HALF * 2 + blur));
    ctx.fillStyle = `rgba(3,3,5,${(0.88 * k).toFixed(3)})`;
    for (let i = 0; i < grooves; i++) {
      const a: number = wrapPi(pose.spin + i * spacing - vp);
      const a1: number = a - GROOVE_HALF - blur;
      const a2: number = a + GROOVE_HALF;
      if (a2 + CHEVRON < -HALF_PI || a1 > HALF_PI) {
        continue;
      }
      ctx.beginPath();
      this.treadPt(ctx, true, xl, cy, r, a1, sinT, vp);
      this.treadPt(ctx, false, cx, cy, r, a1 + CHEVRON, sinT, vp);
      this.treadPt(ctx, false, xr, cy, r, a1, sinT, vp);
      this.treadPt(ctx, false, xr, cy, r, a2, sinT, vp);
      this.treadPt(ctx, false, cx, cy, r, a2 + CHEVRON, sinT, vp);
      this.treadPt(ctx, false, xl, cy, r, a2, sinT, vp);
      ctx.closePath();
      ctx.fill();
    }
  }

  private treadPt(ctx: CanvasRenderingContext2D, move: boolean, x0: number, cy: number, r: number,
                  a: number, sinT: number, vp: number): void {
    const ac: number = Math.max(-HALF_PI, Math.min(HALF_PI, a));
    // 车轮转向时，轮面上的点随前后位置产生横向偏移
    const px: number = x0 - r * Math.cos(ac + vp) * sinT;
    const py: number = cy - r * Math.sin(ac);
    if (move) {
      ctx.moveTo(px, py);
    } else {
      ctx.lineTo(px, py);
    }
  }

  /** 可见侧壁：橡胶侧壁 + 轮辋 + 随车轮转动的五辐条(高速时糊成一片) */
  private drawSidewall(ctx: CanvasRenderingContext2D, fx: KartFx, pal: KartPalette, sx: number, cy: number,
                       r: number, exSigned: number, pose: KartPose, lod: number): void {
    const ex: number = Math.abs(exSigned);
    ctx.beginPath();
    ctx.ellipse(sx, cy, ex, r, 0, 0, TWO_PI);
    ctx.fillStyle = '#26272c';
    ctx.fill();
    if (lod >= 2) {
      ctx.save();
      ctx.clip();
      this.keepBox(sx - ex, cy - r, ex * 2, r * 2);
      this.overlay(ctx, fx.tireV);
      ctx.restore();
      ctx.strokeStyle = 'rgba(255,255,255,0.1)';
      ctx.lineWidth = 0.7;
      ctx.beginPath();
      ctx.ellipse(sx, cy, ex * 0.84, r * 0.84, 0, 0, TWO_PI);
      ctx.stroke();
    }
    const rr: number = 0.62;
    ctx.beginPath();
    ctx.ellipse(sx, cy, ex * rr, r * rr, 0, 0, TWO_PI);
    ctx.fillStyle = pal.rim;
    ctx.fill();
    if (lod < 2) {
      return;
    }
    ctx.save();
    ctx.clip();
    ctx.fillStyle = pal.rimDark;
    ctx.beginPath();
    ctx.ellipse(sx, cy, ex * rr * 0.8, r * rr * 0.8, 0, 0, TWO_PI);
    ctx.fill();
    const blurK: number = clamp01(pose.spinStep / 0.22);
    ctx.globalAlpha = 1 - 0.7 * blurK;
    ctx.strokeStyle = pal.rim;
    ctx.lineWidth = r * 0.12;
    ctx.beginPath();
    for (let i = 0; i < 5; i++) {
      // 向前滚动时，侧壁背面的点向上走：屏幕上表现为朝车头方向旋转
      const a: number = -pose.spin + i * TWO_PI / 5;
      ctx.moveTo(sx, cy);
      ctx.lineTo(sx + Math.cos(a) * exSigned * rr * 0.86, cy - Math.sin(a) * r * rr * 0.86);
    }
    ctx.stroke();
    if (blurK > 0.05) {
      ctx.globalAlpha = 0.45 * blurK;
      ctx.fillStyle = pal.rim;
      ctx.beginPath();
      ctx.ellipse(sx, cy, ex * rr * 0.8, r * rr * 0.8, 0, 0, TWO_PI);
      ctx.fill();
    }
    ctx.globalAlpha = 1;
    this.keepBox(sx - ex * rr, cy - r * rr, ex * rr * 2, r * rr * 2);
    this.overlay(ctx, fx.metal);
    ctx.restore();
    ctx.fillStyle = '#eef0f3';
    ctx.beginPath();
    ctx.ellipse(sx, cy, Math.max(0.3, ex * 0.14), r * 0.14, 0, 0, TWO_PI);
    ctx.fill();
  }

  private drawNose(ctx: CanvasRenderingContext2D, fx: KartFx, pal: KartPalette, lod: number): void {
    const z0: number = 0.76;
    // 驾驶舱前挡板(朝向车手的内侧面)
    this.begin(ctx);
    this.mv(ctx, -26, 7, z0);
    this.ln(ctx, -27, 19, z0);
    this.ln(ctx, 27, 19, z0);
    this.ln(ctx, 26, 7, z0);
    ctx.closePath();
    this.shade(ctx, TRIM, fx.plastic, lod);
    // 车鼻顶面
    this.begin(ctx);
    this.mv(ctx, -27, 19, z0);
    this.ln(ctx, 27, 19, z0);
    this.qd(ctx, 25, 16, 0.97, 16, 12, 1.0);
    this.ln(ctx, -16, 12, 1.0);
    this.qd(ctx, -25, 16, 0.97, -27, 19, z0);
    ctx.closePath();
    this.shade(ctx, pal.light, fx.topPaint, lod);
    if (lod >= 2) {
      this.edge(ctx, 'rgba(255,255,255,0.5)', 0.7, -26, 19, z0, 26, 19, z0);
    }
  }

  /** 侧箱：外侧面(偏航时可见) → 肩部倒角 → 顶面(含条纹) → 后端面，由远及近 */
  private drawPod(ctx: CanvasRenderingContext2D, fx: KartFx, pal: KartPalette, sg: number, lod: number): void {
    const zr: number = 0.22;
    const zf: number = 0.74;
    this.begin(ctx);
    this.mv(ctx, sg * 53, 5, zr);
    this.ln(ctx, sg * 53, 15, zr);
    this.ln(ctx, sg * 50, 12.5, zf);
    this.ln(ctx, sg * 50, 6, zf);
    ctx.closePath();
    this.shade(ctx, pal.side, fx.rearPaint, lod);

    this.begin(ctx);
    this.mv(ctx, sg * 46, 20, zr);
    this.ln(ctx, sg * 53, 15, zr);
    this.ln(ctx, sg * 50, 12.5, zf);
    this.ln(ctx, sg * 44, 17, zf);
    ctx.closePath();
    // 右侧倒角朝向右上方的太阳，更亮
    this.shade(ctx, sg > 0 ? pal.light : pal.body, fx.topPaint, lod);

    this.begin(ctx);
    this.mv(ctx, sg * 26, 20, zr);
    this.ln(ctx, sg * 46, 20, zr);
    this.ln(ctx, sg * 44, 17, zf);
    this.ln(ctx, sg * 25, 17, zf);
    ctx.closePath();
    this.keep();
    ctx.fillStyle = pal.body;
    ctx.fill();
    if (lod >= 2) {
      ctx.save();
      ctx.clip();
      ctx.fillStyle = pal.stripe;
      this.quad(ctx, sg * 33.5, 20, zr, sg * 38.5, 20, zr, sg * 36.8, 17, zf, sg * 32.2, 17, zf);
      ctx.fillStyle = pal.deep;
      this.quad(ctx, sg * 39.6, 20, zr, sg * 40.6, 20, zr, sg * 38.8, 17, zf, sg * 37.8, 17, zf);
      this.overlay(ctx, fx.topPaint);
      ctx.restore();
    }

    this.begin(ctx);
    this.mv(ctx, sg * 26, 5, zr);
    this.ln(ctx, sg * 26, 20, zr);
    this.ln(ctx, sg * 46, 20, zr);
    this.qd(ctx, sg * 51.5, 19.5, zr, sg * 53, 15, zr);
    this.ln(ctx, sg * 53, 5, zr);
    ctx.closePath();
    this.shade(ctx, pal.shade, fx.rearPaint, lod);
    if (lod >= 2) {
      // 顶面与倒角交界的棱线高光、后缘细高光
      this.edge(ctx, 'rgba(255,255,255,0.75)', 0.8, sg * 46, 20, zr, sg * 44, 17, zf);
      this.edge(ctx, 'rgba(255,255,255,0.35)', 0.6, sg * 26.5, 19.8, zr, sg * 45.5, 19.8, zr);
    }
  }

  private drawDriver(ctx: CanvasRenderingContext2D, fx: KartFx, pal: KartPalette, pose: KartPose,
                     lod: number): void {
    const z: number = 0.38;
    // 手臂(肩 → 肘 → 方向盘)，先画以便被躯干盖住根部
    for (let i = 0; i < 2; i++) {
      const sg: number = i === 0 ? -1 : 1;
      ctx.strokeStyle = SUIT;
      ctx.lineWidth = 7;
      ctx.beginPath();
      ctx.moveTo(this.bx(sg * 13.5, 39, z), this.by(sg * 13.5, 39, z));
      ctx.lineTo(this.bx(sg * 21, 31, 0.52), this.by(sg * 21, 31, 0.52));
      ctx.lineTo(this.bx(sg * 12, 33, 0.66), this.by(sg * 12, 33, 0.66));
      ctx.stroke();
      if (lod >= 2) {
        ctx.strokeStyle = SUIT_LIGHT;
        ctx.lineWidth = 2.2;
        ctx.beginPath();
        ctx.moveTo(this.bx(sg * 14, 41.5, z), this.by(sg * 14, 41.5, z));
        ctx.lineTo(this.bx(sg * 21.5, 33.5, 0.52), this.by(sg * 21.5, 33.5, 0.52));
        ctx.stroke();
      }
    }
    // 躯干(赛车服)
    this.begin(ctx);
    this.mv(ctx, -13, 20, z);
    this.ln(ctx, -16.5, 37, z);
    this.qd(ctx, -16.8, 44, z, -10, 44.5, z);
    this.ln(ctx, 10, 44.5, z);
    this.qd(ctx, 16.8, 44, z, 16.5, 37, z);
    this.ln(ctx, 13, 20, z);
    ctx.closePath();
    this.keep();
    ctx.fillStyle = SUIT;
    ctx.fill();
    if (lod >= 2) {
      ctx.save();
      ctx.clip();
      ctx.fillStyle = pal.body;
      this.quad(ctx, -15.5, 20, z, -11.5, 20, z, -12.5, 46, z, -17.5, 46, z);
      this.quad(ctx, 11.5, 20, z, 15.5, 20, z, 17.5, 46, z, 12.5, 46, z);
      ctx.fillStyle = 'rgba(240,244,250,0.9)';
      this.quad(ctx, -18, 38.5, z, 18, 38.5, z, 18, 40.3, z, -18, 40.3, z);
      this.overlay(ctx, fx.fabricH);
      this.overlay(ctx, fx.fabricV);
      ctx.restore();
    }
    // 护颈
    ctx.fillStyle = '#14161b';
    ctx.beginPath();
    ctx.ellipse(this.bx(0, 46, z), this.by(0, 46, z), 8.5 * this.pz(z), 3.4 * this.pz(z), -this.roll, 0, TWO_PI);
    ctx.fill();
    this.drawHelmet(ctx, fx, pal, pose, lod);
  }

  /** 头盔(从后方看到的是后脑壳，不是护目镜)：球面明暗 + 地平线反射 + 镜面高光 */
  private drawHelmet(ctx: CanvasRenderingContext2D, fx: KartFx, pal: KartPalette, pose: KartPose,
                     lod: number): void {
    const z: number = 0.38;
    const p: number = this.pz(z);
    const big: number = 11.8 * p;
    ctx.save();
    ctx.translate(this.bx(pose.lean * 1.8, 55, z), this.by(0, 55, z));
    ctx.rotate(pose.lean * 0.1 - this.roll * 0.6);
    ctx.beginPath();
    ctx.ellipse(0, 0, big * 1.03, big, 0, 0, TWO_PI);
    ctx.fillStyle = pal.body;
    ctx.fill();
    if (lod < 2) {
      ctx.fillStyle = 'rgba(0,0,0,0.25)';
      ctx.beginPath();
      ctx.ellipse(0, big * 0.55, big * 0.9, big * 0.45, 0, 0, Math.PI);
      ctx.fill();
      ctx.restore();
      return;
    }
    ctx.save();
    ctx.clip();
    // 中央条纹：从头顶延伸到后脑，越靠边缘越窄
    ctx.fillStyle = pal.stripe;
    ctx.beginPath();
    ctx.moveTo(-2.4 * p, big);
    ctx.quadraticCurveTo(-3.6 * p, -0.2 * big, -0.8 * p, -big);
    ctx.lineTo(0.8 * p, -big);
    ctx.quadraticCurveTo(3.6 * p, -0.2 * big, 2.4 * p, big);
    ctx.closePath();
    ctx.fill();
    // 下沿开口与内衬
    ctx.fillStyle = '#111317';
    ctx.beginPath();
    ctx.ellipse(0, big * 1.12, big * 0.8, big * 0.44, 0, 0, TWO_PI);
    ctx.fill();
    this.keepBox(-big * 1.03, -big, big * 2.06, big * 2);
    this.overlay(ctx, fx.sphere);
    this.overlay(ctx, fx.sphereHorizon);
    ctx.restore();
    // 清漆镜面高光与右上轮廓光
    ctx.fillStyle = 'rgba(255,255,255,0.85)';
    ctx.beginPath();
    ctx.ellipse(big * 0.36, -big * 0.55, big * 0.22, big * 0.08, -0.5, 0, TWO_PI);
    ctx.fill();
    ctx.strokeStyle = 'rgba(255,255,255,0.4)';
    ctx.lineWidth = 0.8;
    ctx.beginPath();
    ctx.ellipse(0, 0, big * 0.98, big * 0.95, 0, -1.4, -0.2, false);
    ctx.stroke();
    ctx.restore();
  }

  private drawSeat(ctx: CanvasRenderingContext2D, fx: KartFx, lod: number): void {
    const z: number = 0.28;
    this.begin(ctx);
    this.mv(ctx, -16.5, 10, z);
    this.ln(ctx, -18.5, 30, z);
    this.qd(ctx, -18.8, 35.5, z, -13, 35.5, z);
    this.ln(ctx, 13, 35.5, z);
    this.qd(ctx, 18.8, 35.5, z, 18.5, 30, z);
    this.ln(ctx, 16.5, 10, z);
    ctx.closePath();
    this.shade(ctx, '#15171c', fx.plastic, lod);
    if (lod >= 2) {
      this.edge(ctx, 'rgba(255,255,255,0.32)', 0.8, -13, 35.2, z, 13, 35.2, z);
    }
  }

  /** 后轴两端露出的金属轴段 */
  private drawAxle(ctx: CanvasRenderingContext2D, fx: KartFx, lod: number): void {
    const y0: number = this.wy(18.6, REAR_Z);
    const y1: number = this.wy(15.4, REAR_Z);
    for (let i = 0; i < 2; i++) {
      const sg: number = i === 0 ? -1 : 1;
      const xa: number = this.wx(sg * 28, REAR_Z);
      const xb: number = this.wx(sg * 39, REAR_Z);
      const x0: number = Math.min(xa, xb);
      ctx.beginPath();
      ctx.rect(x0, y0, Math.abs(xb - xa), y1 - y0);
      ctx.fillStyle = '#8d949e';
      ctx.fill();
      if (lod >= 2) {
        ctx.save();
        ctx.clip();
        this.keepBox(x0, y0, Math.abs(xb - xa), y1 - y0);
        this.overlay(ctx, fx.metal);
        ctx.restore();
      }
    }
  }

  /** 发动机罩：顶面 + 后端面(鸭尾唇边)，中央双条纹贯穿 */
  private drawDeck(ctx: CanvasRenderingContext2D, fx: KartFx, pal: KartPalette, lod: number): void {
    const zr: number = 0.03;
    const zf: number = 0.25;
    this.begin(ctx);
    this.mv(ctx, -27, 23, zr);
    this.ln(ctx, 27, 23, zr);
    this.ln(ctx, 21, 28, zf);
    this.ln(ctx, -21, 28, zf);
    ctx.closePath();
    this.keep();
    ctx.fillStyle = pal.body;
    ctx.fill();
    if (lod >= 2) {
      ctx.save();
      ctx.clip();
      ctx.fillStyle = pal.stripe;
      this.quad(ctx, -8.5, 23, zr, -3.5, 23, zr, -2.8, 28, zf, -6.8, 28, zf);
      this.quad(ctx, 3.5, 23, zr, 8.5, 23, zr, 6.8, 28, zf, 2.8, 28, zf);
      this.overlay(ctx, fx.topPaint);
      ctx.restore();
    }

    this.begin(ctx);
    this.mv(ctx, -31, 8, zr);
    this.ln(ctx, -31, 19, zr);
    this.qd(ctx, -31, 23, zr, -27, 23, zr);
    this.ln(ctx, 27, 23, zr);
    this.qd(ctx, 31, 23, zr, 31, 19, zr);
    this.ln(ctx, 31, 8, zr);
    ctx.closePath();
    this.keep();
    ctx.fillStyle = pal.shade;
    ctx.fill();
    if (lod >= 2) {
      ctx.save();
      ctx.clip();
      ctx.fillStyle = pal.stripe;
      this.quad(ctx, -8.5, 23.5, zr, -3.5, 23.5, zr, -3.5, 7, zr, -8.5, 7, zr);
      this.quad(ctx, 3.5, 23.5, zr, 8.5, 23.5, zr, 8.5, 7, zr, 3.5, 7, zr);
      // 尾灯凹槽
      ctx.fillStyle = '#1e070a';
      this.quad(ctx, -27, 19.2, zr, -14, 19.2, zr, -14, 13.4, zr, -27, 13.4, zr);
      this.quad(ctx, 14, 19.2, zr, 27, 19.2, zr, 27, 13.4, zr, 14, 13.4, zr);
      this.overlay(ctx, fx.rearPaint);
      ctx.restore();
      this.edge(ctx, 'rgba(255,255,255,0.55)', 0.8, -26.5, 22.8, zr, 26.5, 22.8, zr);
    }
  }

  private drawBumper(ctx: CanvasRenderingContext2D, fx: KartFx, lod: number): void {
    this.begin(ctx);
    this.mv(ctx, -36, 9, 0.02);
    this.ln(ctx, 36, 9, 0.02);
    this.ln(ctx, 34, 1.5, 0);
    this.ln(ctx, -34, 1.5, 0);
    ctx.closePath();
    this.shade(ctx, '#1c1f25', fx.plastic, lod);
    if (lod < 2) {
      return;
    }
    // 扩散器导流片
    ctx.strokeStyle = 'rgba(255,255,255,0.08)';
    ctx.lineWidth = 1;
    ctx.beginPath();
    for (let i = -2; i <= 2; i++) {
      ctx.moveTo(this.bx(i * 10, 8.2, 0.015), this.by(i * 10, 8.2, 0.015));
      ctx.lineTo(this.bx(i * 10, 2.2, 0), this.by(i * 10, 2.2, 0));
    }
    ctx.stroke();
    this.edge(ctx, 'rgba(255,255,255,0.28)', 0.7, -35, 8.8, 0.02, 35, 8.8, 0.02);
  }

  private drawExhaust(ctx: CanvasRenderingContext2D, fx: KartFx, lod: number): void {
    for (let i = 0; i < 2; i++) {
      const sg: number = i === 0 ? -1 : 1;
      const ex: number = this.bx(sg * 6.5, 10.5, 0);
      const ey: number = this.by(sg * 6.5, 10.5, 0);
      ctx.beginPath();
      ctx.ellipse(ex, ey, 3.9, 3.5, 0, 0, TWO_PI);
      ctx.fillStyle = '#b9c0c9';
      ctx.fill();
      if (lod >= 2) {
        ctx.save();
        ctx.clip();
        this.keepBox(ex - 3.9, ey - 3.5, 7.8, 7);
        this.overlay(ctx, fx.metal);
        ctx.restore();
        // 排气管口的烧蓝色
        ctx.strokeStyle = 'rgba(120,90,220,0.4)';
        ctx.lineWidth = 0.8;
        ctx.beginPath();
        ctx.ellipse(ex, ey, 3.1, 2.7, 0, 0, TWO_PI);
        ctx.stroke();
      }
      ctx.fillStyle = '#0c0d10';
      ctx.beginPath();
      ctx.ellipse(ex, ey + 0.2, 2.5, 2.1, 0, 0, TWO_PI);
      ctx.fill();
    }
  }

  /** 尾灯(刹车时点亮并发光)与排气尾焰(踩油门时喷出)，用叠加混合模拟发光 */
  private drawLights(ctx: CanvasRenderingContext2D, fx: KartFx, pose: KartPose, lod: number): void {
    const zr: number = 0.03;
    const b: number = clamp01(pose.brake);
    for (let i = 0; i < 2; i++) {
      const sg: number = i === 0 ? -1 : 1;
      ctx.fillStyle = '#6a1018';
      this.quad(ctx, sg * 26, 18.6, zr, sg * 15, 18.6, zr, sg * 15, 14, zr, sg * 26, 14, zr);
      ctx.globalAlpha = 0.25 + 0.75 * b;
      ctx.fillStyle = '#ff4a42';
      this.quad(ctx, sg * 25.2, 18, zr, sg * 15.8, 18, zr, sg * 15.8, 14.6, zr, sg * 25.2, 14.6, zr);
      ctx.globalAlpha = 1;
      if (lod >= 2) {
        this.edge(ctx, 'rgba(255,220,220,0.5)', 0.5, sg * 25.5, 18.3, zr, sg * 15.5, 18.3, zr);
      }
    }
    if (lod < 2) {
      return;
    }
    ctx.save();
    ctx.globalCompositeOperation = 'lighter';
    ctx.globalAlpha = 0.2 + 0.8 * b;
    const glowR: number = 6 + 10 * b;
    for (let i = 0; i < 2; i++) {
      const sg: number = i === 0 ? -1 : 1;
      this.blob(ctx, fx.glowRed, this.bx(sg * 20.5, 16.3, zr), this.by(sg * 20.5, 16.3, zr), glowR * 1.5, glowR);
    }
    const t: number = clamp01(pose.throttle);
    if (t > 0.03) {
      ctx.globalAlpha = t * (0.6 + 0.4 * pose.flicker);
      const len: number = (5 + 7 * t) * (0.75 + 0.5 * pose.flicker);
      for (let i = 0; i < 2; i++) {
        const sg: number = i === 0 ? -1 : 1;
        // 尾焰朝镜头喷出，屏幕上表现为向下拉长
        this.blob(ctx, fx.flame, this.bx(sg * 6.5, 10.5, 0), this.by(sg * 6.5, 10.5, 0) + len * 0.35,
          len * 0.5, len);
      }
    }
    ctx.restore();
  }

  private blob(ctx: CanvasRenderingContext2D, g: CanvasGradient, x: number, y: number, rx: number, ry: number): void {
    ctx.save();
    ctx.translate(x, y);
    ctx.scale(Math.max(0.01, rx), Math.max(0.01, ry));
    ctx.fillStyle = g;
    ctx.beginPath();
    ctx.arc(0, 0, 1, 0, TWO_PI);
    ctx.fill();
    ctx.restore();
  }
}
