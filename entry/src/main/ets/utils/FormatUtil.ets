/**
 * @file FormatUtil.ets
 * @description 数值格式化工具：带符号数值（涨跌额/涨跌幅）、
 * 中文单位缩写的成交量与成交额文本。所有展示行情数值的页面、
 * 组件与桌面卡片均经由本工具输出统一格式的文本。
 * @author 鸿股通开发团队
 * @date 2026-11-28
 */

/**
 * 数值格式化工具。
 *
 * 无状态静态工具类，纯函数式格式化，不持有任何可变状态。
 *
 * @example
 * ```ts
 * FormatUtil.signed(12.342, 2);        // '+12.34'
 * FormatUtil.signedPercent(-0.564);    // '-0.56%'
 * FormatUtil.volumeText(123456789);    // '1.23亿手'
 * FormatUtil.amountText(45670000);     // '4567.00万'
 * ```
 */
export class FormatUtil {
  /**
   * 格式化为带符号定小数位文本。
   * 正数前加"+"，负数自带"-"，零不加符号。
   *
   * @param v      数值
   * @param digits 保留小数位数
   * @returns 如 +12.34 / -5.60 / 0.00
   */
  static signed(v: number, digits: number): string {
    let t = v.toFixed(digits);
    if (v > 0) {
      t = '+' + t;
    }
    return t;
  }

  /**
   * 格式化为带符号百分比文本（保留 2 位小数）。
   *
   * @param v 涨跌幅百分数值（如 1.234 表示 1.234%）
   * @returns 如 +1.23% / -0.56% / 0.00%
   */
  static signedPercent(v: number): string {
    return FormatUtil.signed(v, 2) + '%';
  }

  /**
   * 格式化成交量（手）为中文单位缩写文本。
   * 亿（>= 1 亿）、万（>= 1 万）、个位三级缩写，均保留 2 位小数。
   *
   * @param vol 成交量（手）
   * @returns 如 1.23亿手 / 4567.80万手 / 890手
   */
  static volumeText(vol: number): string {
    if (vol >= 100000000) {
      return (vol / 100000000).toFixed(2) + '亿手';
    }
    if (vol >= 10000) {
      return (vol / 10000).toFixed(2) + '万手';
    }
    return vol.toFixed(0) + '手';
  }

  /**
   * 格式化成交额（元）为中文单位缩写文本。
   * 亿（>= 1 亿元）、万（>= 1 万元）两级缩写；不足万元直接取整。
   *
   * @param amount 成交额（元）
   * @returns 如 1.23亿 / 456.70万 / 890
   */
  static amountText(amount: number): string {
    if (amount >= 100000000) {
      return (amount / 100000000).toFixed(2) + '亿';
    }
    if (amount >= 10000) {
      return (amount / 10000).toFixed(2) + '万';
    }
    return amount.toFixed(0);
  }
}
