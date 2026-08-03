/**
 * Theme.ets - Immich 视觉常量
 *
 * 色板以常量形式集中导出，便于非 @Builder 代码（如 builder 函数内条件色）
 * 引用。资源侧 $r('app.color.xxx') 仍是首选。
 */

export class Theme {
  static readonly BLACK = '#000000';
  static readonly CARD = '#121212';
  static readonly ELEVATED = '#1E1E1E';
  static readonly CHIP = '#2A2A2A';
  static readonly BRAND = '#4CB2C4';
  static readonly BRAND_PRESSED = '#3A8E9D';
  static readonly TEXT = '#FFFFFF';
  static readonly TEXT_SECONDARY = '#9AA0A6';
  static readonly TEXT_TERTIARY = '#5F6368';
  static readonly DIVIDER = '#FFFFFF14';
  static readonly ERROR = '#EF4444';
  static readonly FAVORITE = '#FACC15';

  /** 网格每行方格数 */
  static readonly GRID_COLUMNS = 3;
  /** 方格间距 */
  static readonly GRID_GAP = 2;
  /** 时间线分组头高度 */
  static readonly HEADER_H = 36;
}
