/**
 * 比赛触控按键，直接画在 Canvas 上，由页面把每根手指的触摸事件转交过来统一命中。
 *
 * 视觉参考 QQ飞车 / 王者荣耀：半透明玻璃底 + 金属描边 + 白色图标，按下时提亮、发光并扩散波纹；
 * 主按键(加速)最大，放在右下角，副按键(刹车)环绕在它的左上方。
 * 交互：方向键按住后左右滑动即可换向；加速与刹车之间也可滑动切换；多指互不干扰。
 */
import { mixHex, rgba } from './KartPainter';

export enum ControlId {
  NONE = -1,
  LEFT = 0,
  RIGHT = 1,
  ACCEL = 2,
  BRAKE = 3,
  PAUSE = 4
}

const COUNT: number = 5;
const RIPPLE_TIME: number = 0.45;

class Finger {
  id: number;
  control: ControlId;

  constructor(id: number, control: ControlId) {
    this.id = id;
    this.control = control;
  }
}

class Circle {
  cx: number = 0;
  cy: number = 0;
  r: number = 1;

  set(cx: number, cy: number, r: number): void {
    this.cx = cx;
    this.cy = cy;
    this.r = r;
  }

  dist(x: number, y: number): number {
    return Math.sqrt((x - this.cx) * (x - this.cx) + (y - this.cy) * (y - this.cy));
  }
}

/** 一类按键的材质，渐变都定义在半径为 1 的单位圆内，绘制时缩放到按键大小 */
class ButtonSkin {
  accent: string;
  shadow: CanvasGradient;
  rim: CanvasGradient;
  disc: CanvasGradient;
  discOn: CanvasGradient;
  glow: CanvasGradient;
  gloss: CanvasGradient;

  constructor(ctx: CanvasRenderingContext2D, accent: string, rim: string[]) {
    this.accent = accent;
    this.shadow = ctx.createRadialGradient(0, 0.06, 0.8, 0, 0.06, 1.3);
    this.shadow.addColorStop(0, 'rgba(0,0,0,0.38)');
    this.shadow.addColorStop(1, 'rgba(0,0,0,0)');
    // 金属环：上亮下暗，底部有一道反光
    this.rim = ctx.createLinearGradient(0, -1, 0, 1);
    this.rim.addColorStop(0, rim[0]);
    this.rim.addColorStop(0.42, rim[1]);
    this.rim.addColorStop(0.78, rim[2]);
    this.rim.addColorStop(1, rim[3]);
    // 玻璃底：中上部略亮，边缘更深
    this.disc = ctx.createRadialGradient(0, -0.38, 0.05, 0, 0, 0.95);
    this.disc.addColorStop(0, 'rgba(96,116,148,0.52)');
    this.disc.addColorStop(0.55, 'rgba(24,32,52,0.6)');
    this.disc.addColorStop(1, 'rgba(8,12,26,0.74)');
    this.discOn = ctx.createRadialGradient(0, -0.38, 0.05, 0, 0, 0.95);
    this.discOn.addColorStop(0, rgba(mixHex(accent, '#ffffff', 0.55), 0.96));
    this.discOn.addColorStop(0.5, rgba(accent, 0.86));
    this.discOn.addColorStop(1, rgba(mixHex(accent, '#000000', 0.45), 0.92));
    this.glow = ctx.createRadialGradient(0, 0, 0.84, 0, 0, 1.4);
    this.glow.addColorStop(0, rgba(accent, 0.42));
    this.glow.addColorStop(1, rgba(accent, 0));
    this.gloss = ctx.createLinearGradient(0, -0.86, 0, -0.08);
    this.gloss.addColorStop(0, 'rgba(255,255,255,0.36)');
    this.gloss.addColorStop(1, 'rgba(255,255,255,0)');
  }
}

export class TouchControls {
  left: boolean = false;
  right: boolean = false;
  accel: boolean = false;
  brake: boolean = false;
  pauseRequested: boolean = false;

  private fingers: Finger[] = [];
  private pressed: boolean[] = [false, false, false, false, false];
  private glow: number[] = [0, 0, 0, 0, 0];
  private ripple: number[] = [9, 9, 9, 9, 9];

  private lw: number = 0;
  private lh: number = 0;
  private btnL: Circle = new Circle();
  private btnR: Circle = new Circle();
  private btnA: Circle = new Circle();
  private btnB: Circle = new Circle();
  private btnP: Circle = new Circle();
  private steerMid: number = 0;
  private steerMaxX: number = 0;
  private steerTop: number = 0;

  private skinSteer: ButtonSkin | null = null;
  private skinAccel: ButtonSkin | null = null;
  private skinBrake: ButtonSkin | null = null;
  private skinPause: ButtonSkin | null = null;

  /** 按画布尺寸(vp)布局，尺寸不变时不重复计算 */
  layout(w: number, h: number): void {
    if (w === this.lw && h === this.lh) {
      return;
    }
    this.lw = w;
    this.lh = h;
    const mx: number = Math.max(24, w * 0.035);
    const my: number = Math.max(14, h * 0.05);
    // 半径(vp)：手机横屏约为 方向键 37、加速 45、刹车 31、暂停 15
    const rs: number = Math.max(30, Math.min(50, h * 0.1));
    const ra: number = Math.max(36, Math.min(60, h * 0.122));
    const rb: number = ra * 0.68;
    const rp: number = Math.max(14, Math.min(20, h * 0.042));
    this.btnL.set(mx + rs, h - my - rs, rs);
    this.btnR.set(mx + rs * 3.55, h - my - rs, rs);
    this.btnA.set(w - mx - ra, h - my - ra, ra);
    // 刹车在加速键左上方约 200° 方向，留出一指宽的间隙
    const d: number = ra + rb + ra * 0.22;
    const ang: number = Math.PI * 200 / 180;
    this.btnB.set(this.btnA.cx + Math.cos(ang) * d, this.btnA.cy + Math.sin(ang) * d, rb);
    this.btnP.set(w - mx - rp, Math.max(8, h * 0.025) + rp, rp);
    this.steerMid = (this.btnL.cx + this.btnR.cx) / 2;
    this.steerMaxX = Math.min(this.btnR.cx + rs * 1.6, w * 0.45);
    this.steerTop = this.btnL.cy - rs * 1.9;
  }

  /** 顶部 HUD 需要给暂停键让位时使用 */
  pauseBottom(): number {
    return this.btnP.cy + this.btnP.r;
  }

  // ---------------- 触摸 ----------------

  pointerDown(id: number, x: number, y: number): void {
    this.removeFinger(id);
    const c: ControlId = this.hitStart(x, y);
    if (c !== ControlId.NONE) {
      this.fingers.push(new Finger(id, c));
      this.refresh();
    }
  }

  pointerMove(id: number, x: number, y: number): void {
    const f: Finger | undefined = this.findFinger(id);
    if (f === undefined) {
      return;
    }
    if (f.control === ControlId.LEFT || f.control === ControlId.RIGHT) {
      // 按住方向键左右滑动直接换向
      f.control = x < this.steerMid ? ControlId.LEFT : ControlId.RIGHT;
    } else if (f.control === ControlId.ACCEL && this.btnB.dist(x, y) <= this.btnB.r * 1.1) {
      f.control = ControlId.BRAKE;
    } else if (f.control === ControlId.BRAKE && this.btnA.dist(x, y) <= this.btnA.r * 1.05) {
      f.control = ControlId.ACCEL;
    }
    this.refresh();
  }

  pointerUp(id: number, x: number, y: number): void {
    const f: Finger | undefined = this.findFinger(id);
    if (f !== undefined && f.control === ControlId.PAUSE && this.btnP.dist(x, y) <= this.btnP.r * 2.4) {
      this.pauseRequested = true;
    }
    this.removeFinger(id);
    this.refresh();
  }

  pointerCancel(id: number): void {
    this.removeFinger(id);
    this.refresh();
  }

  /** 松开所有按键(暂停、开局、结束时调用)，避免按键"粘住" */
  reset(): void {
    this.fingers = [];
    this.pauseRequested = false;
    this.refresh();
  }

  private hitStart(x: number, y: number): ControlId {
    if (this.btnP.dist(x, y) <= this.btnP.r * 1.7) {
      return ControlId.PAUSE;
    }
    if (x <= this.steerMaxX && y >= this.steerTop) {
      return x < this.steerMid ? ControlId.LEFT : ControlId.RIGHT;
    }
    // 判定区比按键外观大一圈，按键缩小后仍好按
    const da: number = this.btnA.dist(x, y) / (this.btnA.r * 1.4);
    const db: number = this.btnB.dist(x, y) / (this.btnB.r * 1.45);
    if (da <= 1 || db <= 1) {
      return da <= db ? ControlId.ACCEL : ControlId.BRAKE;
    }
    return ControlId.NONE;
  }

  private findFinger(id: number): Finger | undefined {
    for (let i = 0; i < this.fingers.length; i++) {
      if (this.fingers[i].id === id) {
        return this.fingers[i];
      }
    }
    return undefined;
  }

  private removeFinger(id: number): void {
    for (let i = this.fingers.length - 1; i >= 0; i--) {
      if (this.fingers[i].id === id) {
        this.fingers.splice(i, 1);
      }
    }
  }

  private refresh(): void {
    for (let c = 0; c < COUNT; c++) {
      let on: boolean = false;
      for (let i = 0; i < this.fingers.length; i++) {
        if (this.fingers[i].control === c) {
          on = true;
          break;
        }
      }
      if (on && !this.pressed[c]) {
        this.ripple[c] = 0;
      }
      this.pressed[c] = on;
    }
    this.left = this.pressed[ControlId.LEFT];
    this.right = this.pressed[ControlId.RIGHT];
    this.accel = this.pressed[ControlId.ACCEL];
    this.brake = this.pressed[ControlId.BRAKE];
  }

  /** 推进按下发光、波纹动画 */
  update(dt: number): void {
    for (let c = 0; c < COUNT; c++) {
      const target: number = this.pressed[c] ? 1 : 0;
      const rate: number = target > this.glow[c] ? 24 : 8;
      this.glow[c] += (target - this.glow[c]) * Math.min(1, dt * rate);
      this.ripple[c] = Math.min(9, this.ripple[c] + dt);
    }
  }

  // ---------------- 绘制 ----------------

  draw(ctx: CanvasRenderingContext2D, w: number, h: number, speedPct: number): void {
    this.layout(w, h);
    this.ensureSkins(ctx);
    const steer: ButtonSkin = this.skinSteer as ButtonSkin;
    const accel: ButtonSkin = this.skinAccel as ButtonSkin;
    const brake: ButtonSkin = this.skinBrake as ButtonSkin;
    const pause: ButtonSkin = this.skinPause as ButtonSkin;
    ctx.save();
    ctx.lineCap = 'round';
    ctx.lineJoin = 'round';
    this.drawButton(ctx, ControlId.LEFT, this.btnL, steer);
    this.drawButton(ctx, ControlId.RIGHT, this.btnR, steer);
    this.drawButton(ctx, ControlId.BRAKE, this.btnB, brake);
    this.drawButton(ctx, ControlId.ACCEL, this.btnA, accel);
    this.drawGauge(ctx, this.btnA, accel, speedPct);
    this.drawButton(ctx, ControlId.PAUSE, this.btnP, pause);
    this.drawLabel(ctx, this.btnA, '加速');
    this.drawLabel(ctx, this.btnB, '刹车');
    ctx.restore();
  }

  private ensureSkins(ctx: CanvasRenderingContext2D): void {
    if (this.skinSteer !== null) {
      return;
    }
    const silver: string[] = ['#f5fbff', '#a9bfd6', '#43566e', '#94abc4'];
    this.skinSteer = new ButtonSkin(ctx, '#38cfff', silver);
    this.skinAccel = new ButtonSkin(ctx, '#ffae22', ['#fff4cf', '#f2bc52', '#7b4d12', '#d29a36']);
    this.skinBrake = new ButtonSkin(ctx, '#ff4f62', ['#ffe4e6', '#ee7a84', '#652029', '#bd5560']);
    this.skinPause = new ButtonSkin(ctx, '#9fdcff', silver);
  }

  private circle(ctx: CanvasRenderingContext2D, r: number): void {
    ctx.beginPath();
    ctx.arc(0, 0, r, 0, Math.PI * 2);
  }

  /** 单个按键：投影 → 按下光晕 → 金属环 → 玻璃底 → 高光 → 图标 → 波纹，全部在单位圆坐标下绘制 */
  private drawButton(ctx: CanvasRenderingContext2D, c: ControlId, b: Circle, skin: ButtonSkin): void {
    const g: number = this.glow[c];
    const r: number = b.r * (1 - 0.06 * g);
    ctx.save();
    ctx.translate(b.cx, b.cy);
    ctx.scale(r, r);
    ctx.fillStyle = skin.shadow;
    this.circle(ctx, 1.32);
    ctx.fill();
    if (g > 0.01) {
      ctx.globalCompositeOperation = 'lighter';
      ctx.globalAlpha = g;
      ctx.fillStyle = skin.glow;
      this.circle(ctx, 1.4);
      ctx.fill();
      ctx.globalCompositeOperation = 'source-over';
      ctx.globalAlpha = 1;
    }
    ctx.globalAlpha = 0.82 + 0.18 * g;
    ctx.fillStyle = skin.rim;
    this.circle(ctx, 1);
    ctx.fill();
    ctx.fillStyle = skin.disc;
    this.circle(ctx, 0.9);
    ctx.fill();
    if (g > 0.01) {
      ctx.globalAlpha = g;
      ctx.fillStyle = skin.discOn;
      ctx.fill();
    }
    ctx.globalAlpha = 1;
    ctx.strokeStyle = 'rgba(255,255,255,0.22)';
    ctx.lineWidth = 0.028;
    ctx.stroke();
    // 玻璃穹顶高光
    ctx.fillStyle = skin.gloss;
    ctx.beginPath();
    ctx.ellipse(0, -0.44, 0.64, 0.36, 0, 0, Math.PI * 2);
    ctx.fill();
    this.drawIcon(ctx, c, skin.accent, g);
    const t: number = this.ripple[c];
    if (t < RIPPLE_TIME) {
      const k: number = t / RIPPLE_TIME;
      ctx.strokeStyle = rgba(mixHex(skin.accent, '#ffffff', 0.4), 0.7 * (1 - k));
      ctx.lineWidth = 0.09 * (1 - k) + 0.02;
      this.circle(ctx, 1 + 0.5 * k);
      ctx.stroke();
    }
    ctx.restore();
  }

  /** 图标先用强调色粗描一遍做辉光，再用白色细描 */
  private drawIcon(ctx: CanvasRenderingContext2D, c: ControlId, accent: string, g: number): void {
    for (let pass = 0; pass < 2; pass++) {
      ctx.strokeStyle = pass === 0 ? rgba(accent, 0.3 + 0.5 * g) : 'rgba(255,255,255,0.96)';
      ctx.lineWidth = pass === 0 ? 0.26 : 0.125;
      ctx.beginPath();
      if (c === ControlId.LEFT || c === ControlId.RIGHT) {
        const d: number = c === ControlId.LEFT ? -1 : 1;
        for (let i = 0; i < 2; i++) {
          const x: number = d * (i * 0.27 - 0.06);
          ctx.moveTo(x - d * 0.17, -0.3);
          ctx.lineTo(x + d * 0.13, 0);
          ctx.lineTo(x - d * 0.17, 0.3);
        }
        ctx.stroke();
      } else if (c === ControlId.ACCEL) {
        for (let i = 0; i < 2; i++) {
          const y: number = -0.2 + i * 0.24;
          ctx.moveTo(-0.3, y + 0.15);
          ctx.lineTo(0, y - 0.11);
          ctx.lineTo(0.3, y + 0.15);
        }
        ctx.stroke();
      } else if (c === ControlId.BRAKE) {
        // 通用的刹车指示符号 (!)
        const cy: number = -0.12;
        ctx.arc(0, cy, 0.27, 0, Math.PI * 2);
        ctx.moveTo(Math.cos(Math.PI * 0.78) * 0.44, cy + Math.sin(Math.PI * 0.78) * 0.44);
        ctx.arc(0, cy, 0.44, Math.PI * 0.78, Math.PI * 1.22);
        ctx.moveTo(Math.cos(-Math.PI * 0.22) * 0.44, cy + Math.sin(-Math.PI * 0.22) * 0.44);
        ctx.arc(0, cy, 0.44, -Math.PI * 0.22, Math.PI * 0.22);
        ctx.moveTo(0, cy - 0.14);
        ctx.lineTo(0, cy + 0.03);
        ctx.moveTo(0, cy + 0.13);
        ctx.lineTo(0, cy + 0.135);
        ctx.stroke();
      } else if (c === ControlId.PAUSE) {
        ctx.moveTo(-0.17, -0.27);
        ctx.lineTo(-0.17, 0.27);
        ctx.moveTo(0.17, -0.27);
        ctx.lineTo(0.17, 0.27);
        ctx.stroke();
      }
    }
  }

  /** 加速键外圈的车速弧(下方开口 90°) */
  private drawGauge(ctx: CanvasRenderingContext2D, b: Circle, skin: ButtonSkin, speedPct: number): void {
    const r: number = b.r * (1 - 0.06 * this.glow[ControlId.ACCEL]) * 1.13;
    const a0: number = Math.PI * 0.75;
    const sweep: number = Math.PI * 1.5;
    ctx.lineWidth = Math.max(2.5, b.r * 0.07);
    ctx.strokeStyle = 'rgba(255,255,255,0.16)';
    ctx.beginPath();
    ctx.arc(b.cx, b.cy, r, a0, a0 + sweep);
    ctx.stroke();
    const p: number = Math.max(0, Math.min(1, speedPct));
    if (p > 0.005) {
      ctx.strokeStyle = rgba(mixHex(skin.accent, '#ffffff', 0.25), 0.95);
      ctx.beginPath();
      ctx.arc(b.cx, b.cy, r, a0, a0 + sweep * p);
      ctx.stroke();
    }
  }

  private drawLabel(ctx: CanvasRenderingContext2D, b: Circle, text: string): void {
    // Canvas 的 font 里 px 是物理像素，按钮尺寸是 vp，所以字号也用 vp
    const fs: number = Math.max(9, Math.round(b.r * 0.26));
    ctx.font = `bold ${fs}vp sans-serif`;
    ctx.textAlign = 'center';
    ctx.textBaseline = 'middle';
    ctx.fillStyle = 'rgba(255,255,255,0.92)';
    ctx.fillText(text, b.cx, b.cy + b.r * 0.5);
    ctx.textBaseline = 'alphabetic';
    ctx.textAlign = 'left';
  }
}
