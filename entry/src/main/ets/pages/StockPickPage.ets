/**
 * @file StockPickPage.ets
 * @description 自选股选择页（@Entry）。在全 A 股目录中搜索
 * （代码前缀优先/名称包含，300ms 防抖），按分组切换目标，
 * 点选"+ 添加/已添加"将股票加入或移出当前分组；整行点击可
 * 跳转K线页预览。分组变化实时同步。
 * @author 鸿股通开发团队
 * @date 2026-11-28
 */

import { StockQuote } from '../model/StockQuote';
import { StockGroup } from '../model/StockGroup';
import { DirectoryEntry } from '../model/DirectoryEntry';
import { GroupService } from '../service/GroupService';
import { QuoteService } from '../service/QuoteService';
import { StockDirectoryService } from '../service/StockDirectoryService';
import { FormatUtil } from '../utils/FormatUtil';
import { KLinePageParams } from './KLinePage';

/**
 * 选股页路由参数：目标分组 ID（添加/移除的目标分组）。
 */
export class StockPickPageParams {
  readonly targetGroupId: string;

  /**
   * @param targetGroupId 目标分组 ID
   */
  constructor(targetGroupId: string) {
    this.targetGroupId = targetGroupId;
  }
}

/**
 * 列表行（行情快照拷贝，驱动重绘）。
 * 含 added 标志标记该股票是否已在当前分组中。
 */
class PickRow {
  /** 股票代码 */
  code: string = '';
  /** 股票名称 */
  name: string = '';
  /** 现价文本（无行情时 '--'） */
  price: string = '--';
  /** 涨跌幅文本（无行情时 '--'） */
  pct: string = '--';
  /** 涨跌方向颜色 */
  color: string = '#999999';
  /** 是否已在当前分组 */
  added: boolean = false;
}

/**
 * 自选股选择页：全A股目录搜索（代码前缀优先/名称包含），选择分组
 * 添加/移除自选。
 *
 * 行情联动：搜索结果前 50 只代码注入 QuoteService 预览集合；
 * 分组变化经 GroupService 订阅同步按钮状态。
 */
@Entry
@Component
struct StockPickPage {
  /** 搜索结果上限 */
  static readonly RESULT_LIMIT: number = 200;
  /** 搜索防抖时长（ms） */
  static readonly SEARCH_DEBOUNCE_MS: number = 300;
  /** 搜索关键字 */
  @State keyword: string = '';
  /** 当前目标分组 ID */
  @State currentGroupId: string = '';
  /** 全部分组（切换目标） */
  @State groups: StockGroup[] = [];
  /** 展示行数据（快照） */
  @State rows: PickRow[] = [];
  /** 目录搜索结果（原始条目） */
  private results: DirectoryEntry[] = [];
  /** 搜索防抖定时器句柄 */
  private searchDebounce: number = -1;
  /** 行情刷新回调（重建行快照） */
  private quoteListener = (quotes: StockQuote[]): void => {
    this.rebuildRows();
  };
  /** 分组变更回调（同步分组列表与按钮状态） */
  private groupListener = (): void => {
    this.groups = GroupService.getInstance().getGroups();
    this.rebuildRows();
  };

  /**
   * 页面挂载：解析目标分组参数（缺省取第一个分组），执行首屏搜索，
   * 订阅行情与分组变化。
   */
  aboutToAppear(): void {
    const params = this.getUIContext().getRouter().getParams() as StockPickPageParams;
    let target = '';
    // 参数校验：仅接受字符串分组 ID
    if (params !== undefined && params !== null && typeof params.targetGroupId === 'string') {
      target = params.targetGroupId;
    }
    const groups = GroupService.getInstance().getGroups();
    this.groups = groups;
    // 目标分组：优先路由参数，缺省取第一个分组
    if (target.length > 0) {
      this.currentGroupId = target;
    } else if (groups.length > 0) {
      this.currentGroupId = groups[0].id;
    }
    this.runSearch();
    QuoteService.getInstance().addListener(this.quoteListener);
    GroupService.getInstance().subscribe(this.groupListener);
  }

  /**
   * 页面卸载：清理防抖定时器并注销行情/分组订阅。
   */
  aboutToDisappear(): void {
    if (this.searchDebounce >= 0) {
      clearTimeout(this.searchDebounce);
      this.searchDebounce = -1;
    }
    QuoteService.getInstance().removeListener(this.quoteListener);
    GroupService.getInstance().unsubscribe(this.groupListener);
  }

  /**
   * 关键字变化处理：更新关键字并重启 300ms 防抖定时器。
   *
   * @param value 最新输入文本
   */
  private onKeywordChange(value: string): void {
    this.keyword = value;
    // 重置防抖：新输入使旧定时器失效
    if (this.searchDebounce >= 0) {
      clearTimeout(this.searchDebounce);
    }
    this.searchDebounce = setTimeout(() => {
      this.searchDebounce = -1;
      this.runSearch();
    }, StockPickPage.SEARCH_DEBOUNCE_MS);
  }

  /**
   * 执行搜索并更新预览轮询代码（供行情显示）。
   * 结果前 50 只注入 QuoteService 预览集合。
   */
  private runSearch(): void {
    this.results = StockDirectoryService.getInstance().search(this.keyword, StockPickPage.RESULT_LIMIT);
    this.rebuildRows();
    // 前 50 只进入轮询预览集合（PREVIEW_CAP 上限）
    const codes: string[] = [];
    for (let i = 0; i < this.results.length && codes.length < 50; i++) {
      codes.push(this.results[i].code);
    }
    QuoteService.getInstance().setPreviewCodes(codes);
  }

  /**
   * 由搜索结果+行情+分组状态重建行数据。
   * 行内容：目录名称/代码 + 行情快照（现价/涨跌幅/方向色）+
   * 当前分组归属标志。
   */
  private rebuildRows(): void {
    const list: PickRow[] = [];
    for (let i = 0; i < this.results.length; i++) {
      const e = this.results[i];
      const row = new PickRow();
      row.code = e.code;
      row.name = e.name;
      const q = QuoteService.getInstance().getQuote(e.code);
      if (q !== null) {
        row.price = q.currentPrice.toFixed(2);
        row.pct = FormatUtil.signedPercent(q.changePercent);
        // 涨跌方向着色
        if (q.changePercent > 0) {
          row.color = '#E64340';
        } else if (q.changePercent < 0) {
          row.color = '#0A9C56';
        } else {
          row.color = '#666666';
        }
      }
      // 当前分组归属标志（驱动按钮文案/样式）
      row.added = this.inGroup(e.code);
      list.push(row);
    }
    this.rows = list;
  }

  /**
   * 判断代码是否属于当前目标分组。
   *
   * @param code 股票代码
   * @returns 在当前分组中返回 true
   */
  private inGroup(code: string): boolean {
    for (let i = 0; i < this.groups.length; i++) {
      if (this.groups[i].id === this.currentGroupId) {
        return this.groups[i].stockCodes.indexOf(code) >= 0;
      }
    }
    return false;
  }

  /**
   * 切换股票在当前分组中的归属：已在则移除，不在则添加。
   *
   * @param code 股票代码
   */
  private toggleStock(code: string): void {
    if (this.currentGroupId.length === 0) {
      return; // 无目标分组时不允许操作
    }
    if (this.inGroup(code)) {
      GroupService.getInstance().removeStock(this.currentGroupId, code);
    } else {
      GroupService.getInstance().addStock(this.currentGroupId, code);
    }
  }

  /**
   * 切换目标分组并重建行数据（更新按钮状态）。
   *
   * @param id 分组 ID
   */
  private selectGroup(id: string): void {
    this.currentGroupId = id;
    this.rebuildRows();
  }

  /**
   * 分组药丸文本色（选中主题蓝，未选中灰）。
   *
   * @param id 分组 ID
   * @returns 十六进制颜色字符串
   */
  private groupPillColor(id: string): string {
    return this.currentGroupId === id ? '#2A5CAA' : '#888888';
  }

  /**
   * 分组药丸背景色（选中浅蓝，未选中白）。
   *
   * @param id 分组 ID
   * @returns 十六进制颜色字符串
   */
  private groupPillBg(id: string): string {
    return this.currentGroupId === id ? '#EBF0FA' : '#FFFFFF';
  }

  /**
   * 分组药丸键片段（选中态变化时强制 ForEach 刷新）。
   *
   * @param id 分组 ID
   * @returns '1' 选中 / '0' 未选中
   */
  private groupPillKey(id: string): string {
    return this.currentGroupId === id ? '1' : '0';
  }

  /**
   * 返回上一页。
   */
  private goBack(): void {
    this.getUIContext().getRouter().back();
  }

  /**
   * 跳转K线页（整行点击预览该股票）。
   *
   * @param code 股票代码
   */
  private goKLine(code: string): void {
    this.getUIContext().getRouter().pushUrl({
      url: 'pages/KLinePage',
      params: new KLinePageParams(code)
    }).catch(() => {
    });
  }

  /**
   * 页面骨架：返回栏 → 分组药丸（横向滚动）→ 搜索框 → 结果列表
   * （无分组/无结果空态）。
   */
  build() {
    Column() {
      // 顶部返回栏
      Row() {
        Text('<')
          .fontSize(24)
          .fontColor('#222222')
          .padding({ left: 4, right: 12, top: 6, bottom: 6 })
          .onClick(() => {
            this.goBack();
          })
        Text('添加自选')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor('#222222')
        Blank()
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 6 })

      // 目标分组切换药丸（横向滚动）
      Scroll() {
        Row({ space: 8 }) {
          ForEach(this.groups, (g: StockGroup) => {
            Text(g.name)
              .fontSize(13)
              .fontColor(this.groupPillColor(g.id))
              .backgroundColor(this.groupPillBg(g.id))
              .padding({ left: 14, right: 14, top: 6, bottom: 6 })
              .borderRadius(16)
              .onClick(() => {
                this.selectGroup(g.id);
              })
          }, (g: StockGroup) => g.id + '|' + g.name + '|' + this.groupPillKey(g.id))
        }
        .padding({ left: 12, right: 12 })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
      .margin({ top: 8 })

      // 搜索框（防抖触发目录搜索）
      Row() {
        Search({ placeholder: '搜索名称或代码（全A股）' })
          .layoutWeight(1)
          .height(40)
          .onChange((value: string) => {
            this.onKeywordChange(value);
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 10 })

      if (this.groups.length === 0) {
        // 空态：无分组引导
        Column() {
          Text('暂无分组')
            .fontSize(14)
            .fontColor('#999999')
          Text('请先在分组管理中创建分组')
            .fontSize(12)
            .fontColor('#BBBBBB')
            .margin({ top: 4 })
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        if (this.rows.length === 0) {
          // 空态：无匹配结果
          Column() {
            Text('无匹配结果')
              .fontSize(14)
              .fontColor('#999999')
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
        } else {
          // 结果列表：名称/代码 + 现价/涨跌幅 + 添加按钮（整行点击进K线）
          List({ space: 8 }) {
            ForEach(this.rows, (row: PickRow) => {
              ListItem() {
                Row() {
                  Column() {
                    Text(row.name)
                      .fontSize(15)
                      .fontWeight(FontWeight.Medium)
                      .fontColor('#222222')
                    Text(row.code)
                      .fontSize(11)
                      .fontColor('#999999')
                      .margin({ top: 2 })
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  Text(row.price)
                    .fontSize(14)
                    .fontColor(row.color)
                  Text(row.pct)
                    .fontSize(12)
                    .fontColor(row.color)
                    .width(64)
                    .textAlign(TextAlign.End)
                    .margin({ left: 8 })

                  // 添加/移除按钮：已添加灰色、未添加主题蓝
                  Text(row.added ? '已添加' : '+ 添加')
                    .fontSize(13)
                    .fontColor(Color.White)
                    .backgroundColor(row.added ? '#BFBFBF' : '#2A5CAA')
                    .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                    .borderRadius(14)
                    .margin({ left: 12 })
                    .onClick(() => {
                      this.toggleStock(row.code);
                    })
                }
                .width('100%')
                .padding({ left: 14, right: 14, top: 10, bottom: 10 })
                .borderRadius(8)
                .backgroundColor(Color.White)
                .alignItems(VerticalAlign.Center)
                .onClick(() => {
                  this.goKLine(row.code);
                })
              }
            }, (row: PickRow) => row.code + '|' + row.price + '|' + row.pct + '|' + (row.added ? '1' : '0'))
          }
          .layoutWeight(1)
          .width('100%')
          .padding({ left: 12, right: 12, top: 10 })
          .scrollBar(BarState.Off)
        }
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#F5F6F8')
  }
}
