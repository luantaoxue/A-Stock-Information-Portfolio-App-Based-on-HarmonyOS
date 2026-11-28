/**
 * @file KLineChart.ets
 * @description K线图通用图表组件。基于 Canvas 自绘实现：
 * 蜡烛图（阳线空心）+ MA5/MA10/MA20 均线 + 成交量副图 + 触摸十字光标
 * 与数据浮层。手势交互：单指左右拖动平移历史，双指捏合缩放可见
 * 蜡烛数（以双指中点为锚点），支持自适应日期轴与最新价虚线标签。
 * @author 鸿股通开发团队
 * @date 2026-11-28
 */

import { KLineData, KLinePeriod } from '../model/KLineData';
import { ChartUtil, PriceRange } from '../utils/ChartUtil';
import { FormatUtil } from '../utils/FormatUtil';

/**
 * K线图组件：蜡烛图（阳线空心）+ MA5/MA10/MA20 + 成交量副图 + 触摸十字光标。
 * 手势：单指左右拖动平移历史，双指捏合缩放可见蜡烛数（以双指中点为锚点）。
 *
 * 视口模型：以 endIndex（可见区最后一根K线绝对索引）+ visibleCount
 * （可见蜡烛数）确定可见窗口 [viewStart, endIndex]；平移只改 endIndex，
 * 缩放改 visibleCount 并尽量保持锚点K线的屏幕位置不变。
 *
 * 使用方式：
 * ```ts
 * KLineChart({ kLines: this.kLines, period: KLinePeriod.DAILY,
 *   onChartClick: () => {} })
 * ```
 */
@Component
export struct KLineChart {
  /** K线数据（父组件同步；变化时触发 onDataChange 重绘） */
  @Prop @Watch('onDataChange') kLines: KLineData[] = [];
  /** 周期（决定日期轴文本格式：日K取MM-DD，周/月K取YYYY-MM） */
  @Prop period: KLinePeriod = KLinePeriod.DAILY;
  /** 上涨色（红） */
  @Prop upColor: string = '#E64340';
  /** 下跌色（绿） */
  @Prop downColor: string = '#0A9C56';
  private crossIndex: number = -1;      // 十字光标（K线绝对索引，-1不显示）
  private visibleCount: number = 60;    // 可见蜡烛数（双指缩放调整）
  private endIndex: number = -1;        // 可见区最后一根K线的绝对索引
  private lastDataLen: number = -1;     // 最近一次渲染的数据长度（判断是否跟随右缘）
  private minVisible: number = 15;      // 缩放上限：可见最少蜡烛数
  private maxVisible: number = 240;     // 缩放下限：可见最多蜡烛数
  private panSlop: number = 4;          // 判定横向拖动的位移阈值(px)
  private touchMode: number = 0;        // 0无 1按下 2拖动中 3双指缩放中
  private downX: number = 0;            // 按下点横坐标（拖动判定基准）
  private lastX: number = 0;            // 上一帧横坐标（增量平移计算）
  private panRemainder: number = 0;         // 拖动未整除一根K线的像素余量
  private pinchStartDist: number = 0;        // 捏合起始双指距离
  private pinchStartCount: number = 0;       // 捏合起始可见蜡烛数
  private pinchAnchorIndex: number = 0;     // 双指中点对应的K线绝对索引
  private pinchAnchorFraction: number = 1;  // 锚点在可见窗口内的比例位置(0~1)
  private chartWidth: number = 0;      // 画布宽（onAreaChange 更新）
  private chartHeight: number = 0;     // 画布高（onAreaChange 更新）
  private padTop: number = 18;         // 顶部留白（图例+价格区上边界）
  private padBottom: number = 18;      // 底部留白（日期轴区域）
  private gap: number = 6;          // 价格区与成交量区间隔
  private volRatio: number = 0.24;  // 成交量区高度占比
  private minVolH: number = 28;     // 成交量区最小高度
  private settings: RenderingContextSettings = new RenderingContextSettings(true); // 抗锯齿渲染设置
  private context2d: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings); // 2D 绘图上下文

  /**
   * 组件布局：全尺寸 Canvas，监听尺寸变化与触摸事件。
   */
  build() {
    Column() {
      Canvas(this.context2d)
        .width('100%')
        .height('100%')
        .onAreaChange((oldArea: Area, newArea: Area) => {
          this.updateChartSize(newArea);
        })
        .onTouch((event: TouchEvent) => {
          this.onTouchEvent(event);
        })
    }
    .width('100%')
    .height('100%')
  }

  /**
   * 数据更新回调（@Watch）：原视角贴着右缘(或越界)则跟随新右缘；
   * 正在浏览历史时保持位置。
   * 数据清空时复位视口与光标。
   */
  private onDataChange(): void {
    const n = this.kLines.length;
    // 原视角是否贴右缘：endIndex 未初始化或等于旧数据最后一根
    const wasRight = this.endIndex < 0 || this.endIndex === this.lastDataLen - 1;
    this.lastDataLen = n;
    if (n === 0) {
      // 空数据：复位视口与光标
      this.endIndex = -1;
      this.crossIndex = -1;
      this.drawChart();
      return;
    }
    // 贴右缘或旧索引越界：跟随新数据右缘（自动滚动到最新）
    if (wasRight || this.endIndex > n - 1) {
      this.endIndex = n - 1;
    }
    // 光标越界则隐藏
    if (this.crossIndex > n - 1) {
      this.crossIndex = -1;
    }
    this.drawChart();
  }

  /**
   * 画布尺寸变化（首次布局/旋转）：记录宽高并重绘。
   *
   * @param area 新的区域信息
   */
  private updateChartSize(area: Area): void {
    const w = area.width;
    const h = area.height;
    if (typeof w === 'number' && typeof h === 'number') {
      this.chartWidth = w;
      this.chartHeight = h;
      this.drawChart();
    }
  }

  /**
   * 触摸事件分发：抬起/取消复位触摸态；双指走捏合逻辑，单指走
   * 光标+拖动逻辑；无数据或画布未布局时忽略。
   *
   * @param event 触摸事件
   */
  private onTouchEvent(event: TouchEvent): void {
    if (this.kLines.length === 0 || this.chartWidth <= 0) {
      return;
    }
    if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      this.touchMode = 0;
      return;
    }
    const touches = event.touches;
    if (touches.length >= 2) {
      // 双指：捏合缩放
      this.onPinch(touches[0], touches[1]);
      return;
    }
    if (touches.length === 1) {
      // 单指：十字光标 + 拖动平移
      this.onSingleTouch(event.type, touches[0]);
    }
  }

  /**
   * 单指处理：按下/移动显示十字光标；横向拖动平移K线（十字跟随手指）。
   * 拖动采用像素余量累计：不足一根K线宽度的位移暂存 panRemainder，
   * 累计满一根才平移一格，避免快速拖动丢帧。
   *
   * @param type 触摸类型（Down / Move）
   * @param t    触摸点信息
   */
  private onSingleTouch(type: TouchType, t: TouchObject): void {
    if (type === TouchType.Down) {
      // 按下：初始化拖动基准并立即显示十字光标
      this.touchMode = 1;
      this.downX = t.x;
      this.lastX = t.x;
      this.panRemainder = 0;
      this.updateCrossByX(t.x);
      return;
    }
    if (type === TouchType.Move) {
      if (this.touchMode === 3) {
        return; // 双指缩放刚结束，忽略残留单指移动
      }
      // 超过拖动阈值才升级为拖动态，避免点击误判为拖动
      if (this.touchMode === 1 && Math.abs(t.x - this.downX) > this.panSlop) {
        this.touchMode = 2;
      }
      if (this.touchMode === 2) {
        // 像素余量累计：向左拖（正增量）查看更晚K线，向右拖查看更早
        this.panRemainder += t.x - this.lastX;
        const step = this.candleStep();
        if (step > 0) {
          const shift = Math.round(-this.panRemainder / step);
          if (shift !== 0) {
            this.endIndex = this.clampEndIndex(this.endIndex + shift);
            // 消耗已平移的像素量
            this.panRemainder += shift * step;
          }
        }
      }
      this.updateCrossByX(t.x);
      this.lastX = t.x;
    }
  }

  /**
   * 按横坐标更新十字光标索引并重绘（索引未变化也重绘以跟随拖动）。
   *
   * @param x 触摸横坐标
   */
  private updateCrossByX(x: number): void {
    const index = this.indexAtX(x);
    if (index >= 0 && index !== this.crossIndex) {
      this.crossIndex = index;
    }
    this.drawChart();
  }

  /**
   * 双指捏合：张开缩小可见数量（放大），合拢增加可见数量（缩小），
   * 锚点K线位置尽量不动。
   * 首帧记录起始距离、起始数量与锚点K线（双指中点所在K线及其在
   * 窗口内的比例位置）；后续帧按当前距离反比缩放 newCount，
   * 再依据锚点比例反推窗口起点，最后夹取边界。
   *
   * @param a 第一触摸点
   * @param b 第二触摸点
   */
  private onPinch(a: TouchObject, b: TouchObject): void {
    const dx = a.x - b.x;
    const dy = a.y - b.y;
    const dist = Math.sqrt(dx * dx + dy * dy);
    if (this.touchMode !== 3) {
      // 捏合首帧：记录基准量
      this.touchMode = 3;
      this.pinchStartDist = dist > 1 ? dist : 1;
      this.pinchStartCount = this.visibleCount;
      // 锚点取双指中点所在K线（取不到则退化为当前右缘）
      let anchor = this.indexAtX((a.x + b.x) / 2);
      if (anchor < 0) {
        anchor = this.endIndex;
      }
      this.pinchAnchorIndex = anchor;
      const count = this.viewCount();
      // 锚点K线中心在可见窗口内的比例位置（0~1）
      this.pinchAnchorFraction = count > 1 ? (anchor - this.viewStart() + 0.5) / count : 1;
      return;
    }
    if (dist <= 1) {
      return; // 双指重合，距离无效
    }
    // 距离反比缩放：双指张开（dist增大）→ 可见数变少（放大）
    let newCount = Math.round(this.pinchStartCount * this.pinchStartDist / dist);
    if (newCount < this.minVisible) {
      newCount = this.minVisible;   // 缩放上限保护
    }
    if (newCount > this.maxVisible) {
      newCount = this.maxVisible;   // 缩放下限保护
    }
    const n = this.kLines.length;
    // 依据锚点比例反推新窗口起点，保持锚点屏幕位置稳定
    let newStart = Math.round(this.pinchAnchorIndex + 0.5 - this.pinchAnchorFraction * newCount);
    let newEnd = newStart + newCount - 1;
    if (newStart < 0) {
      newStart = 0;
      newEnd = newCount - 1;      // 左越界：贴左缘
    }
    if (newEnd > n - 1) {
      newEnd = n - 1;
      newStart = Math.max(0, newEnd - newCount + 1); // 右越界：贴右缘
    }
    this.visibleCount = newCount;
    this.endIndex = this.clampEndIndex(newEnd);
    this.drawChart();
  }

  /**
   * 可见蜡烛数（夹到 [minVisible, maxVisible] 且不超过数据量）。
   *
   * @returns 实际可见蜡烛数
   */
  private viewCount(): number {
    const n = this.kLines.length;
    let count = this.visibleCount;
    if (count < this.minVisible) {
      count = this.minVisible;
    }
    if (count > this.maxVisible) {
      count = this.maxVisible;
    }
    if (count > n) {
      count = n; // 数据不足时以数据量为准
    }
    if (count < 1) {
      count = 1;
    }
    return count;
  }

  /**
   * 可见窗口起始K线的绝对索引（由 endIndex 与 count 反推并夹取边界）。
   *
   * @returns 可见窗口起始索引
   */
  private viewStart(): number {
    const n = this.kLines.length;
    const count = this.viewCount();
    let start = this.endIndex - count + 1;
    if (start < 0) {
      start = 0;
    }
    if (start > n - count) {
      start = n - count;
    }
    return start;
  }

  /**
   * 夹取 endIndex 合法范围：不能超过数据最后一根，也不能小到
   * 窗口起点越界（至少能显示 count 根）。
   *
   * @param end 待夹取的右缘索引
   * @returns 合法的 endIndex
   */
  private clampEndIndex(end: number): number {
    const n = this.kLines.length;
    if (n === 0) {
      return -1;
    }
    const count = this.viewCount();
    if (end > n - 1) {
      end = n - 1;      // 右边界：数据最后一根
    }
    if (end < count - 1) {
      end = count - 1;  // 左边界：保证窗口能容纳 count 根
    }
    return end;
  }

  /**
   * 触摸横坐标 -> K线绝对索引（限制在可见区内）。
   *
   * @param x 触摸横坐标
   * @returns 对应K线绝对索引；无数据返回 -1
   */
  private indexAtX(x: number): number {
    const n = this.kLines.length;
    if (n === 0 || this.chartWidth <= 0) {
      return -1;
    }
    const count = this.viewCount();
    const step = this.chartWidth / count;
    const start = this.viewStart();
    let index = start + Math.floor(x / step);
    if (index < start) {
      index = start;
    }
    if (index > start + count - 1) {
      index = start + count - 1;
    }
    return index;
  }

  /**
   * 单根K线占用的像素宽度（画布宽 / 可见数）。
   *
   * @returns 每根K线的像素步长（无数据返回 1 防除零）
   */
  private candleStep(): number {
    const count = this.viewCount();
    if (count <= 0) {
      return 1;
    }
    return this.chartWidth / count;
  }

  /**
   * 价格 -> 价格区纵坐标（线性映射，最高价在顶部）。
   *
   * @param price 价格
   * @param range 可见区价格范围
   * @param kH    价格区高度
   * @returns 画布纵坐标
   */
  private yOf(price: number, range: PriceRange, kH: number): number {
    return this.padTop + (range.max - price) / range.span() * kH;
  }

  /**
   * 右对齐文本起始横坐标（手动计算，不依赖 textAlign）。
   *
   * @param ctx   绘图上下文（用于测量文本宽度）
   * @param text  文本内容
   * @param right 右边界横坐标
   * @returns 文本起始横坐标
   */
  private rightTextX(ctx: CanvasRenderingContext2D, text: string, right: number): number {
    return right - ctx.measureText(text).width;
  }

  /**
   * 居中文本起始横坐标（限制在画布内）。
   *
   * @param ctx      绘图上下文
   * @param text     文本内容
   * @param centerX  期望中心横坐标
   * @param w        画布宽度
   * @returns 文本起始横坐标
   */
  private centerTextX(ctx: CanvasRenderingContext2D, text: string, centerX: number, w: number): number {
    const tw = ctx.measureText(text).width;
    let x = centerX - tw / 2;
    if (x < 0) {
      x = 0;
    }
    if (x + tw > w) {
      x = w - tw;
    }
    return x;
  }

  /**
   * 主绘制流程：清屏 → 计算视口与分区 → 分层绘制。
   * 分区（自上而下）：顶部图例区 / 价格区 / 间隔 / 成交量区 / 底部日期轴。
   * 价格范围与成交量峰值按可见区计算（随平移/缩放自适应），
   * 均线按全量数据计算（保证可见区左缘的MA值正确）。
   */
  private drawChart(): void {
    const ctx = this.context2d;
    const w = this.chartWidth;
    const h = this.chartHeight;
    if (w <= 0 || h <= 0) {
      return;
    }
    ctx.clearRect(0, 0, w, h);
    const all = this.kLines;
    const n = all.length;
    if (n === 0) {
      return;
    }
    // 首次绘制：视口贴右缘
    this.endIndex = this.clampEndIndex(this.endIndex < 0 ? n - 1 : this.endIndex);
    this.lastDataLen = n;
    const start = this.viewStart();
    const count = this.viewCount();
    // 提取可见区切片
    const view: KLineData[] = [];
    for (let i = start; i < start + count; i++) {
      view.push(all[i]);
    }
    // 分区：顶部图例区 / 价格区 / 间隔 / 成交量区 / 底部日期轴
    const totalPlot = h - this.padTop - this.padBottom;
    // 成交量区高度：占比 volRatio 且不低于 minVolH、不超过总量 40%
    const volH = Math.min(Math.max(totalPlot * this.volRatio, this.minVolH), totalPlot * 0.4);
    const kH = totalPlot - volH - this.gap;      // 价格区高度
    const volTop = this.padTop + kH + this.gap;  // 成交量区顶部纵坐标
    // 价格范围、成交量峰值按可见区计算，随平移/缩放自适应
    const range = ChartUtil.calcPriceRange(view);
    range.expand(); // 略微外扩，防止极值贴边
    const step = w / count;                             // 单根K线像素步长
    const bodyW = Math.max(2, Math.min(step * 0.7, 12)); // 蜡烛实体宽（上限12px）
    // 均线按全量数据计算，保证可见区左缘的MA值正确
    const ma5 = ChartUtil.calcMA(all, 5);
    const ma10 = ChartUtil.calcMA(all, 10);
    const ma20 = ChartUtil.calcMA(all, 20);
    // 图例取值索引：光标在可见区取光标处，否则取可见区最后一根
    const legendIndex = this.crossIndex >= start && this.crossIndex < start + count
      ? this.crossIndex : start + count - 1;
    // 可见区成交量峰值（量柱归一化基准）
    let maxVol = 0;
    for (let i = 0; i < count; i++) {
      if (view[i].volume > maxVol) {
        maxVol = view[i].volume;
      }
    }
    if (maxVol <= 0) {
      maxVol = 1; // 防除零
    }
    // 分层绘制顺序：网格 → 图例 → 蜡烛 → 均线 → 最新价线 → 量能 → 日期轴 → 十字光标
    this.drawPriceGrid(ctx, w, range, kH);
    this.drawLegend(ctx, ma5, ma10, ma20, legendIndex);
    this.drawCandles(ctx, view, step, range, kH, bodyW);
    this.drawMaLine(ctx, ma5, start, count, step, range, kH, '#F5A623');
    this.drawMaLine(ctx, ma10, start, count, step, range, kH, '#9B59B6');
    this.drawMaLine(ctx, ma20, start, count, step, range, kH, '#4A90D9');
    this.drawLastPriceLine(ctx, view, range, kH, w);
    this.drawVolumePanel(ctx, view, step, volTop, volH, bodyW, maxVol, legendIndex - start, w);
    this.drawDateAxis(ctx, view, step, w, h);
    // 光标命中可见区才绘制十字线与浮层
    if (this.crossIndex >= start && this.crossIndex < start + count) {
      this.drawCross(ctx, all, start, step, range, kH, volTop, volH, w, h);
    }
  }

  /**
   * 横向网格 + 右侧价格刻度（4 等分价格区，自上而下标注价格）。
   *
   * @param ctx   绘图上下文
   * @param w     画布宽度
   * @param range 可见区价格范围
   * @param kH    价格区高度
   */
  private drawPriceGrid(ctx: CanvasRenderingContext2D, w: number, range: PriceRange, kH: number): void {
    ctx.font = '9px sans-serif';
    const gridCount = 4;
    for (let i = 0; i <= gridCount; i++) {
      const y = this.padTop + kH * i / gridCount;
      // 网格线
      ctx.strokeStyle = '#EEEEEE';
      ctx.lineWidth = 0.5;
      ctx.beginPath();
      ctx.moveTo(0, y);
      ctx.lineTo(w, y);
      ctx.stroke();
      // 右侧价格刻度（顶部为最高价）
      const price = range.max - range.span() * i / gridCount;
      const text = price.toFixed(2);
      ctx.fillStyle = '#AAAAAA';
      ctx.fillText(text, this.rightTextX(ctx, text, w - 2), y - 3);
    }
  }

  /**
   * 顶部均线图例（MA5/MA10/MA20，取光标处或可见区最后一根的值）。
   *
   * @param ctx          绘图上下文
   * @param ma5          MA5 序列（全量）
   * @param ma10         MA10 序列（全量）
   * @param ma20         MA20 序列（全量）
   * @param legendIndex  图例取值K线绝对索引
   */
  private drawLegend(ctx: CanvasRenderingContext2D, ma5: number[], ma10: number[], ma20: number[],
    legendIndex: number): void {
    ctx.font = '9px sans-serif';
    let x = 2;
    x = this.drawLegendItem(ctx, 'MA5', ma5[legendIndex], '#F5A623', x);
    x = this.drawLegendItem(ctx, 'MA10', ma10[legendIndex], '#9B59B6', x);
    this.drawLegendItem(ctx, 'MA20', ma20[legendIndex], '#4A90D9', x);
  }

  /**
   * 绘制单个图例项（"标签 值"），返回下一项起始横坐标。
   * MA 值无效（<=0，序列前部不足周期数）时显示 '--'。
   *
   * @param ctx      绘图上下文
   * @param label    图例标签（MA5 等）
   * @param maValue  均线值
   * @param color    图例颜色（与均线颜色一致）
   * @param startX   本项起始横坐标
   * @returns 下一项起始横坐标
   */
  private drawLegendItem(ctx: CanvasRenderingContext2D, label: string, maValue: number,
    color: string, startX: number): number {
    const text = label + ' ' + (maValue > 0 ? maValue.toFixed(2) : '--');
    ctx.fillStyle = color;
    ctx.fillText(text, startX, 11);
    return startX + ctx.measureText(text).width + 8;
  }

  /**
   * 绘制蜡烛：先画高低影线（上下影线细线），再画实体
   * （阳线空心、阴线实心）；阳线实体宽不足 3px 时退化为实心。
   *
   * @param ctx   绘图上下文
   * @param view  可见区K线切片
   * @param step  单根K线像素步长
   * @param range 可见区价格范围
   * @param kH    价格区高度
   * @param bodyW 蜡烛实体宽
   */
  private drawCandles(ctx: CanvasRenderingContext2D, view: KLineData[], step: number,
    range: PriceRange, kH: number, bodyW: number): void {
    const n = view.length;
    for (let i = 0; i < n; i++) {
      const k = view[i];
      const isUp = k.close >= k.open;             // 收>=开 视为阳线
      const color = isUp ? this.upColor : this.downColor;
      const xCenter = step * (i + 0.5);           // 蜡烛中心横坐标
      // 影线：最高价到最低价的竖线
      ctx.strokeStyle = color;
      ctx.fillStyle = color;
      ctx.lineWidth = 1;
      ctx.beginPath();
      ctx.moveTo(xCenter, this.yOf(k.high, range, kH));
      ctx.lineTo(xCenter, this.yOf(k.low, range, kH));
      ctx.stroke();
      // 实体：上下边取开收盘的映射（注意 y 轴向下）
      const top = this.yOf(Math.max(k.open, k.close), range, kH);
      const bottom = this.yOf(Math.min(k.open, k.close), range, kH);
      const bodyH = Math.max(1, bottom - top);    // 最小 1px 防止一字线消失
      if (isUp && bodyW >= 3) {
        ctx.strokeRect(xCenter - bodyW / 2, top, bodyW, bodyH); // 阳线空心
      } else {
        ctx.fillRect(xCenter - bodyW / 2, top, bodyW, bodyH);   // 阴线实心（或窄阳线）
      }
    }
  }

  /**
   * 绘制均线（MA5/MA10/MA20 通用）：按全量序列取可见区段折线，
   * 无效值（<=0）跳过，线段自动跨过缺口连续。
   *
   * @param ctx   绘图上下文
   * @param ma    均线序列（全量，与 kLines 等长）
   * @param start 可见窗口起始绝对索引
   * @param count 可见蜡烛数
   * @param step  单根K线像素步长
   * @param range 可见区价格范围
   * @param kH    价格区高度
   * @param color 均线颜色
   */
  private drawMaLine(ctx: CanvasRenderingContext2D, ma: number[], start: number, count: number,
    step: number, range: PriceRange, kH: number, color: string): void {
    ctx.strokeStyle = color;
    ctx.lineWidth = 1;
    ctx.beginPath();
    let started = false;
    for (let i = start; i < start + count; i++) {
      if (ma[i] <= 0) {
        continue; // 序列前部不足周期数时跳过
      }
      const x = step * (i - start + 0.5);
      const y = this.yOf(ma[i], range, kH);
      if (!started) {
        ctx.moveTo(x, y);
        started = true;
      } else {
        ctx.lineTo(x, y);
      }
    }
    ctx.stroke();
  }

  /**
   * 绘制可见区最后一根收盘价虚线 + 右侧价格标签。
   * 虚线颜色随最后一根K线阴阳（收>=开用上涨色）。
   *
   * @param ctx   绘图上下文
   * @param view  可见区K线切片
   * @param range 可见区价格范围
   * @param kH    价格区高度
   * @param w     画布宽度
   */
  private drawLastPriceLine(ctx: CanvasRenderingContext2D, view: KLineData[],
    range: PriceRange, kH: number, w: number): void {
    const last = view[view.length - 1];
    const color = last.close >= last.open ? this.upColor : this.downColor;
    const y = this.yOf(last.close, range, kH);
    // 虚线横穿价格区
    ctx.strokeStyle = color;
    ctx.lineWidth = 0.5;
    ctx.setLineDash([3, 3]);
    ctx.beginPath();
    ctx.moveTo(0, y);
    ctx.lineTo(w, y);
    ctx.stroke();
    ctx.setLineDash([]);
    // 右侧实底价格标签（白字居中）
    ctx.font = '9px sans-serif';
    const text = last.close.toFixed(2);
    const tagW = ctx.measureText(text).width + 8;
    const tagH = 13;
    ctx.fillStyle = color;
    ctx.fillRect(w - tagW - 1, y - tagH / 2, tagW, tagH);
    ctx.fillStyle = '#FFFFFF';
    ctx.fillText(text, w - tagW / 2 - ctx.measureText(text).width / 2, y + 3.25);
  }

  /**
   * 成交量副图：涨跌着色柱 + 峰值标注（legendIndex 为可见区内索引）。
   * 区域头部左侧显示当前光标处（或最后一根）成交量，右侧显示可见区
   * 峰值；量柱高度按峰值归一化（预留 12px 头部空间）。
   *
   * @param ctx         绘图上下文
   * @param view        可见区K线切片
   * @param step        单根K线像素步长
   * @param volTop      成交量区顶部纵坐标
   * @param volH        成交量区高度
   * @param bodyW       量柱宽度
   * @param maxVol      可见区成交量峰值
   * @param legendIndex 图例取值K线的可见区内索引
   * @param w           画布宽度
   */
  private drawVolumePanel(ctx: CanvasRenderingContext2D, view: KLineData[], step: number,
    volTop: number, volH: number, bodyW: number, maxVol: number, legendIndex: number, w: number): void {
    const n = view.length;
    ctx.font = '8px sans-serif';
    // 区域头部：左当前量、右峰值量
    const legendK = view[legendIndex];
    const legendColor = legendK.close >= legendK.open ? this.upColor : this.downColor;
    ctx.fillStyle = legendColor;
    ctx.fillText('VOL ' + FormatUtil.volumeText(legendK.volume), 2, volTop + 8);
    const maxText = FormatUtil.volumeText(maxVol);
    ctx.fillStyle = '#AAAAAA';
    ctx.fillText(maxText, this.rightTextX(ctx, maxText, w - 2), volTop + 8);
    // 量柱（预留12px头部）
    const barAreaH = volH - 12;
    for (let i = 0; i < n; i++) {
      const k = view[i];
      if (k.volume <= 0) {
        continue;
      }
      // 高度按峰值归一化，自底部向上生长，涨跌着色
      const barH = Math.max(1, k.volume / maxVol * barAreaH);
      ctx.fillStyle = k.close >= k.open ? this.upColor : this.downColor;
      ctx.fillRect(step * (i + 0.5) - bodyW / 2, volTop + volH - barH, bodyW, barH);
    }
  }

  /**
   * 自适应日期轴：日K显示MM-DD，周/月K显示YYYY-MM。
   * 刻度数量按画布宽度自适应（3~8 个），均匀取样。
   *
   * @param ctx   绘图上下文
   * @param view  可见区K线切片
   * @param step  单根K线像素步长
   * @param w     画布宽度
   * @param h     画布高度（日期轴绘制在底部留白区）
   */
  private drawDateAxis(ctx: CanvasRenderingContext2D, view: KLineData[], step: number,
    w: number, h: number): void {
    const n = view.length;
    ctx.font = '9px sans-serif';
    ctx.fillStyle = '#999999';
    // 刻度数量：每 80px 一个，夹到 [3, 8]
    const count = Math.max(3, Math.min(8, Math.floor(w / 80)));
    for (let i = 0; i < count; i++) {
      // 均匀取样可见区内的K线索引
      const idx = Math.round(i * (n - 1) / (count - 1));
      const text = this.period === KLinePeriod.DAILY
        ? view[idx].date.substring(5)      // 日K：MM-DD
        : view[idx].date.substring(0, 7);  // 周/月K：YYYY-MM
      ctx.fillText(text, this.centerTextX(ctx, text, step * (idx + 0.5), w), h - 5);
    }
  }

  /**
   * 十字光标：竖线贯穿价格区与量能区 + 收盘价水平虚线 + 数据浮层。
   *
   * @param ctx     绘图上下文
   * @param all     全量K线数据
   * @param start   可见窗口起始绝对索引
   * @param step    单根K线像素步长
   * @param range   可见区价格范围
   * @param kH      价格区高度
   * @param volTop  成交量区顶部纵坐标
   * @param volH    成交量区高度
   * @param w       画布宽度
   * @param h       画布高度
   */
  private drawCross(ctx: CanvasRenderingContext2D, all: KLineData[], start: number, step: number,
    range: PriceRange, kH: number, volTop: number, volH: number, w: number, h: number): void {
    const idx = this.crossIndex;
    const k = all[idx];
    const xCenter = step * (idx - start + 0.5);
    const yClose = this.yOf(k.close, range, kH);
    // 竖线：贯穿价格区与成交量区
    ctx.strokeStyle = '#888888';
    ctx.lineWidth = 0.5;
    ctx.setLineDash([4, 4]);
    ctx.beginPath();
    ctx.moveTo(xCenter, this.padTop);
    ctx.lineTo(xCenter, volTop + volH);
    ctx.stroke();
    // 横线：光标K线收盘价
    ctx.beginPath();
    ctx.moveTo(0, yClose);
    ctx.lineTo(w, yClose);
    ctx.stroke();
    ctx.setLineDash([]);
    // 数据浮层（自动避开右缘）
    this.drawTooltip(ctx, all, idx, xCenter, w);
  }

  /**
   * 光标数据浮层：靠近右缘时自动翻转到左侧。
   * 内容：日期、开高低收、相对前收盘的涨跌额与涨跌幅、成交量；
   * 涨跌行按涨跌方向着色。
   *
   * @param ctx      绘图上下文
   * @param kLines   全量K线数据（需读取前一根收盘价）
   * @param idx      光标K线绝对索引
   * @param xCenter  光标中心横坐标
   * @param w        画布宽度
   */
  private drawTooltip(ctx: CanvasRenderingContext2D, kLines: KLineData[],
    idx: number, xCenter: number, w: number): void {
    const k = kLines[idx];
    const prevClose = idx > 0 ? kLines[idx - 1].close : k.open; // 前收盘（首根用自身开盘价）
    const diff = k.close - prevClose;
    const pct = prevClose !== 0 ? diff / prevClose * 100 : 0;
    const diffColor = diff >= 0 ? this.upColor : this.downColor;
    // 浮层文本行（与绘制顺序一致）
    const lines: string[] = [
      k.date,
      '开:' + k.open.toFixed(2) + '  高:' + k.high.toFixed(2),
      '低:' + k.low.toFixed(2) + '  收:' + k.close.toFixed(2),
      '涨跌:' + FormatUtil.signed(diff, 2) + ' (' + FormatUtil.signedPercent(pct) + ')',
      '量:' + FormatUtil.volumeText(k.volume)
    ];
    ctx.font = '9px sans-serif';
    // 浮层宽度取最长行
    let boxW = 0;
    for (let i = 0; i < lines.length; i++) {
      const lw = ctx.measureText(lines[i]).width;
      if (lw > boxW) {
        boxW = lw;
      }
    }
    boxW += 12;
    const lineH = 12;
    const boxH = lines.length * lineH + 8;
    // 默认在光标右侧，靠近右缘时翻转到左侧，最小不越出左缘
    let boxX = xCenter + 10;
    if (boxX + boxW > w - 2) {
      boxX = xCenter - 10 - boxW;
    }
    if (boxX < 2) {
      boxX = 2;
    }
    const boxY = this.padTop + 2;
    // 半透明深色背景
    ctx.fillStyle = 'rgba(38,42,50,0.92)';
    ctx.fillRect(boxX, boxY, boxW, boxH);
    // 逐行绘制：标题白色、涨跌行方向色、其余浅灰
    for (let i = 0; i < lines.length; i++) {
      if (i === 0) {
        ctx.fillStyle = '#FFFFFF';
      } else if (i === 3) {
        ctx.fillStyle = diffColor;
      } else {
        ctx.fillStyle = '#DDDDDD';
      }
      ctx.fillText(lines[i], boxX + 6, boxY + 15 + i * lineH);
    }
  }
}
