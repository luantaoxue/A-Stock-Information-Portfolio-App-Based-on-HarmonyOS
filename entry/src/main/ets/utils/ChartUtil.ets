/**
 * @file ChartUtil.ets
 * @description K线图表的坐标计算工具：价格范围（PriceRange）的纳入与扩展、
 * K线数据的最值区间计算以及移动平均线（MA）计算。
 * KLineChart 组件依据这些结果完成"价格 -> 画布纵坐标"的换算。
 * @author 鸿股通开发团队
 * @date 2026-11-28
 */

import { KLineData } from '../model/KLineData';

/**
 * 价格范围。
 *
 * 记录一段 K 线数据的最低价与最高价区间，并提供纳入新价格、
 * 扩展边距的能力，是蜡烛图纵轴刻度换算的基准。
 *
 * @example
 * ```ts
 * const range = new PriceRange();
 * range.include(10.5);
 * range.include(9.2);
 * range.expand(); // 上下各留 5% 边距
 * const span = range.span();
 * ```
 */
export class PriceRange {
  min: number = 0;  // 区间最低价
  max: number = 1;  // 区间最高价

  /**
   * 纳入一个价格，按需扩张区间边界。
   *
   * @param v 待纳入的价格（通常为某根 K 线的最低价或最高价）
   */
  include(v: number): void {
    if (v < this.min) {
      this.min = v;
    }
    if (v > this.max) {
      this.max = v;
    }
  }

  /**
   * 上下留 5% 边距，避免蜡烛紧贴画布边缘。
   * 区间跨度为 0（如仅一根 K 线且高低相等）时强制扩展为 [min, min+1]。
   */
  expand(): void {
    const span = this.max - this.min;
    if (span <= 0) {
      this.max = this.min + 1;
      return;
    }
    this.min -= span * 0.05;
    this.max += span * 0.05;
  }

  /**
   * 计算区间跨度。
   *
   * @returns 最高价与最低价之差（恒为非负数）
   */
  span(): number {
    return this.max - this.min;
  }
}

/**
 * 图表工具。
 *
 * 无状态静态工具类，提供 K 线价格范围与移动平均线的纯函数计算。
 */
export class ChartUtil {
  /**
   * 计算K线的价格范围。
   * 遍历全部 K 线的最低价与最高价，返回完整覆盖的最小价格区间。
   *
   * @param kLines K线数据列表（空列表返回默认 [0, 1] 区间）
   * @returns 覆盖全部 K 线高低价的 PriceRange（未扩展边距）
   */
  static calcPriceRange(kLines: KLineData[]): PriceRange {
    const range = new PriceRange();
    if (kLines.length === 0) {
      return range;
    }
    range.min = kLines[0].low;
    range.max = kLines[0].high;
    for (let i = 0; i < kLines.length; i++) {
      range.include(kLines[i].low);
      range.include(kLines[i].high);
    }
    return range;
  }

  /**
   * 计算移动平均线（收盘价 MA），滑动窗口求均值。
   *
   * 结果长度与 kLines 一致；前 period-1 个位置因窗口不满输出 0
   * （绘制层按"值 <= 0 视为无效"跳过）。
   *
   * @param kLines K线数据列表（按时间升序）
   * @param period 均线周期（如 5 / 10 / 20）
   * @returns 与入参等长的均值数组；窗口未满处为 0
   * @example
   * ```ts
   * const ma5 = ChartUtil.calcMA(kLines, 5);
   * ```
   */
  static calcMA(kLines: KLineData[], period: number): number[] {
    const result: number[] = [];
    let sum = 0;
    for (let i = 0; i < kLines.length; i++) {
      // 滑动窗口：纳入最新收盘价，窗口滑出时扣除最旧收盘价，避免重复求和
      sum += kLines[i].close;
      if (i >= period) {
        sum -= kLines[i - period].close;
      }
      if (i >= period - 1) {
        result.push(sum / period);
      } else {
        result.push(0);
      }
    }
    return result;
  }
}
