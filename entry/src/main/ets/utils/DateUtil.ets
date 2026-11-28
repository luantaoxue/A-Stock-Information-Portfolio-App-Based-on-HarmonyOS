/**
 * @file DateUtil.ets
 * @description 日期时间工具集：格式化（日期/时钟/日期时间）、聚合键
 * （日/周/月键，用于K线聚合与随机种子）、交易日推算（跳过周末）与解析。
 * MockDataService、KLineChart、WidgetService 等模块均依赖本工具。
 * @author 鸿股通开发团队
 * @date 2026-11-28
 */

/**
 * 日期时间工具。
 *
 * 无状态静态工具类。所有格式化/聚合键方法均基于本地时区。
 */
export class DateUtil {
  /**
   * 数字补零（内部辅助）。
   *
   * @param n 待补零的数字（0~99）
   * @returns 小于 10 时返回补零后的两位字符串；否则返回原数字字符串
   */
  private static pad(n: number): string {
    if (n < 10) {
      return '0' + n.toString();
    }
    return n.toString();
  }

  /**
   * 格式化为 YYYY-MM-DD。
   *
   * @param ts 毫秒时间戳
   * @returns 如 2026-11-28
   */
  static formatDate(ts: number): string {
    const d = new Date(ts);
    return d.getFullYear() + '-' + DateUtil.pad(d.getMonth() + 1) + '-' + DateUtil.pad(d.getDate());
  }

  /**
   * 生成日聚合键 YYYYMMDD。
   * 同一天的任意时刻生成相同键，用作K线周/月聚合的分组键与模拟数据的随机种子。
   *
   * @param d 日期对象
   * @returns 如 20261128
   */
  static dayKeyOfDate(d: Date): string {
    return d.getFullYear().toString() + DateUtil.pad(d.getMonth() + 1) + DateUtil.pad(d.getDate());
  }

  /**
   * 由毫秒时间戳生成日聚合键（dayKeyOfDate 的时间戳便捷封装）。
   *
   * @param ts 毫秒时间戳
   * @returns 如 20261128
   */
  static dayKey(ts: number): string {
    return DateUtil.dayKeyOfDate(new Date(ts));
  }

  /**
   * 格式化为 HH:MM。
   *
   * @param ts 毫秒时间戳
   * @returns 如 16:30（24 小时制）
   */
  static formatClock(ts: number): string {
    const d = new Date(ts);
    return DateUtil.pad(d.getHours()) + ':' + DateUtil.pad(d.getMinutes());
  }

  /**
   * 格式化为 MM-DD HH:MM。
   * 用于提醒触发历史等需要同时展示日期与时间的场景。
   *
   * @param ts 毫秒时间戳
   * @returns 如 11-28 16:30
   */
  static formatDateTime(ts: number): string {
    const d = new Date(ts);
    return DateUtil.pad(d.getMonth() + 1) + '-' + DateUtil.pad(d.getDate()) + ' ' +
      DateUtil.pad(d.getHours()) + ':' + DateUtil.pad(d.getMinutes());
  }

  /**
   * 生成周聚合键：YYYYWww。
   * 以当年 1 月 1 日为起点、按自然日差值除以 7 计算周序号（非 ISO 周口径，
   * 仅保证同一周内的日期得到相同键）。
   *
   * @param d 日期对象
   * @returns 如 2026W47
   */
  static weekKeyOfDate(d: Date): string {
    const start = new Date(d.getFullYear(), 0, 1);
    const diff = d.getTime() - start.getTime();
    const week = Math.floor(diff / (7 * 24 * 3600 * 1000));
    return d.getFullYear().toString() + 'W' + week.toString();
  }

  /**
   * 生成月聚合键：YYYYMM。
   *
   * @param d 日期对象
   * @returns 如 202611
   */
  static monthKeyOfDate(d: Date): string {
    return d.getFullYear().toString() + DateUtil.pad(d.getMonth() + 1);
  }

  /**
   * 判断是否周末。
   *
   * @param d 日期对象
   * @returns 周六（6）或周日（0）返回 true；工作日返回 false
   */
  static isWeekend(d: Date): boolean {
    const day = d.getDay();
    return day === 0 || day === 6;
  }

  /**
   * 计算上一个交易日（逐日回退并跳过周末，不考虑法定节假日）。
   *
   * @param d 起始日期（不含本身，从其前一天开始回退）
   * @returns 早于 d 的最近一个工作日
   */
  static prevTradingDay(d: Date): Date {
    const r = new Date(d.getTime());
    do {
      r.setDate(r.getDate() - 1);
    } while (DateUtil.isWeekend(r));
    return r;
  }

  /**
   * 由 YYYYMMDD 日聚合键解析日期。
   *
   * @param key 8 位日键字符串（如 20261128）
   * @returns 对应的本地时区日期对象（时分秒为 0）
   */
  static dateFromDayKey(key: string): Date {
    const y = Number(key.substring(0, 4));
    const m = Number(key.substring(4, 6));
    const day = Number(key.substring(6, 8));
    return new Date(y, m - 1, day);
  }

  /**
   * 由 YYYY-MM-DD 文本解析日期。
   * K线周/月聚合时用于将 KLineData.date 还原为 Date 以计算聚合键。
   *
   * @param text 日期文本（如 2026-11-28）
   * @returns 对应的本地时区日期对象（时分秒为 0）
   */
  static parseDate(text: string): Date {
    const parts = text.split('-');
    const y = Number(parts[0]);
    const m = Number(parts[1]);
    const day = Number(parts[2]);
    return new Date(y, m - 1, day);
  }
}
