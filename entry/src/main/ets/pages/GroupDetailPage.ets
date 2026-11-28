/**
 * @file GroupDetailPage.ets
 * @description 分组详情页（@Entry）。展示单个自选分组的组内统计
 * （数量/平均涨跌/上涨下跌家数/总成交量/平均股价）与成员行情列表
 * （可移除成员、整行点击跳转K线、悬浮"+"继续添加）。
 * 分组或行情变化实时刷新；分组被删除时自动返回。
 * @author 鸿股通开发团队
 * @date 2026-11-28
 */

import { StockQuote } from '../model/StockQuote';
import { GroupStats, GroupStatsResult } from '../model/StockGroup';
import { GroupService } from '../service/GroupService';
import { QuoteService } from '../service/QuoteService';
import { FormatUtil } from '../utils/FormatUtil';
import { KLinePageParams } from './KLinePage';
import { StockPickPageParams } from './StockPickPage';

/**
 * 分组详情页路由参数：目标分组 ID。
 */
export class GroupDetailPageParams {
  readonly groupId: string;

  /**
   * @param groupId 分组 ID
   */
  constructor(groupId: string) {
    this.groupId = groupId;
  }
}

/**
 * 分组详情页：组内统计 + 成员列表（可移除/继续添加）。
 * 订阅 GroupService（分组变更，含成员增删与分组删除）与
 * QuoteService（行情刷新）双数据源。
 */
@Entry
@Component
struct GroupDetailPage {
  /** 目标分组 ID */
  @State groupId: string = '';
  /** 分组名称 */
  @State groupName: string = '';
  /** 成员行情列表 */
  @State memberQuotes: StockQuote[] = [];
  /** 组内统计结果 */
  @State stats: GroupStatsResult = new GroupStatsResult();
  /** 分组变更回调（成员增删/重命名/删除） */
  private groupListener = (): void => {
    this.refreshGroup();
  };
  /** 行情刷新回调（刷新成员行情与统计） */
  private quoteListener = (quotes: StockQuote[]): void => {
    this.refreshMembers();
  };

  /**
   * 页面挂载：解析分组 ID 参数，初始化分组数据并订阅
   * 分组与行情双数据源。
   */
  aboutToAppear(): void {
    const params = this.getUIContext().getRouter().getParams() as GroupDetailPageParams;
    let gid = '';
    // 参数校验：仅接受非空字符串分组 ID
    if (params !== undefined && params !== null && typeof params.groupId === 'string' && params.groupId.length > 0) {
      gid = params.groupId;
    }
    this.groupId = gid;
    this.refreshGroup();
    GroupService.getInstance().subscribe(this.groupListener);
    QuoteService.getInstance().addListener(this.quoteListener);
  }

  /**
   * 页面卸载：注销分组与行情订阅。
   */
  aboutToDisappear(): void {
    GroupService.getInstance().unsubscribe(this.groupListener);
    QuoteService.getInstance().removeListener(this.quoteListener);
  }

  /**
   * 刷新分组信息：分组已被删除时自动返回上一页，
   * 否则更新分组名并刷新成员列表。
   */
  private refreshGroup(): void {
    const g = GroupService.getInstance().getGroup(this.groupId);
    if (g === null) {
      // 分组已被删除（分组管理页移除）：自动退出详情
      this.getUIContext().getRouter().back();
      return;
    }
    this.groupName = g.name;
    this.refreshMembers();
  }

  /**
   * 刷新成员行情与组内统计：逐代码取行情快照，
   * 以 GroupStats.compute 汇总统计。
   */
  private refreshMembers(): void {
    const g = GroupService.getInstance().getGroup(this.groupId);
    if (g === null) {
      // 分组不存在：清空展示数据
      this.memberQuotes = [];
      this.stats = new GroupStatsResult();
      return;
    }
    // 汇总成员行情（无行情的代码跳过）
    const qs = QuoteService.getInstance();
    const quotes: StockQuote[] = [];
    for (let i = 0; i < g.stockCodes.length; i++) {
      const q = qs.getQuote(g.stockCodes[i]);
      if (q !== null) {
        quotes.push(q);
      }
    }
    this.memberQuotes = quotes;
    // 计算组内统计（数量/均值/涨跌家数/总量/均价）
    this.stats = GroupStats.compute(quotes);
  }

  /**
   * 移除分组成员。
   *
   * @param code 成员股票代码
   */
  private removeMember(code: string): void {
    GroupService.getInstance().removeStock(this.groupId, code);
  }

  /**
   * 组平均涨跌文本色：涨红、跌绿、平灰。
   *
   * @returns 十六进制颜色字符串
   */
  private avgColor(): string {
    if (this.stats.avgChangePercent > 0) {
      return '#E64340';
    }
    if (this.stats.avgChangePercent < 0) {
      return '#0A9C56';
    }
    return '#666666';
  }

  /**
   * 涨跌方向文本色：涨红、跌绿、平灰。
   *
   * @param chg 涨跌幅
   * @returns 十六进制颜色字符串
   */
  private changeColor(chg: number): string {
    if (chg > 0) {
      return '#E64340';
    }
    if (chg < 0) {
      return '#0A9C56';
    }
    return '#666666';
  }

  /**
   * 返回上一页。
   */
  private goBack(): void {
    this.getUIContext().getRouter().back();
  }

  /**
   * 跳转K线页。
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
   * 跳转选股页继续添加成员（携带当前分组 ID）。
   */
  private goAddMember(): void {
    this.getUIContext().getRouter().pushUrl({
      url: 'pages/StockPickPage',
      params: new StockPickPageParams(this.groupId)
    }).catch(() => {
    });
  }

  /**
   * 页面骨架：返回栏 → 统计卡片 → 成员列表（空态引导），
   * 右下角悬浮"+"按钮添加成员。
   */
  build() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      Column() {
        // 顶部返回栏：返回键 + 分组名
        Row() {
          Text('<')
            .fontSize(24)
            .fontColor('#222222')
            .padding({ left: 4, right: 12, top: 6, bottom: 6 })
            .onClick(() => {
              this.goBack();
            })
          Text(this.groupName)
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor('#222222')
          Blank()
        }
        .width('100%')
        .padding({ left: 12, right: 12, top: 6 })

        // 组内统计卡片：四列主统计 + 两行辅助统计
        Column() {
          Row() {
            Column() {
              Text('数量')
                .fontSize(11)
                .fontColor('#999999')
              Text(this.stats.count + '只')
                .fontSize(15)
                .fontWeight(FontWeight.Bold)
                .fontColor('#333333')
                .margin({ top: 2 })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            Column() {
              Text('平均涨跌')
                .fontSize(11)
                .fontColor('#999999')
              Text(FormatUtil.signedPercent(this.stats.avgChangePercent))
                .fontSize(15)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.avgColor())
                .margin({ top: 2 })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            Column() {
              Text('上涨')
                .fontSize(11)
                .fontColor('#999999')
              Text(this.stats.upCount + '')
                .fontSize(15)
                .fontWeight(FontWeight.Bold)
                .fontColor('#E64340')
                .margin({ top: 2 })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            Column() {
              Text('下跌')
                .fontSize(11)
                .fontColor('#999999')
              Text(this.stats.downCount + '')
                .fontSize(15)
                .fontWeight(FontWeight.Bold)
                .fontColor('#0A9C56')
                .margin({ top: 2 })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
          }
          .width('100%')

          // 辅助统计：总成交量 + 平均股价
          Row() {
            Text('总成交量 ' + FormatUtil.volumeText(this.stats.totalVolume))
              .fontSize(11)
              .fontColor('#999999')
            Blank()
            Text('平均股价 ' + this.stats.avgPrice.toFixed(2))
              .fontSize(11)
              .fontColor('#999999')
          }
          .width('100%')
          .margin({ top: 10 })
        }
        .width('100%')
        .padding(14)
        .borderRadius(10)
        .backgroundColor(Color.White)
        .margin({ left: 16, right: 16, top: 12 })

        if (this.memberQuotes.length === 0) {
          // 空态：引导添加成员
          Column() {
            Text('分组暂无成员')
              .fontSize(14)
              .fontColor('#999999')
            Text('点击右下角 + 添加')
              .fontSize(12)
              .fontColor('#BBBBBB')
              .margin({ top: 4 })
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
        } else {
          // 成员列表：名称/代码 + 现价/涨跌幅 + 移除按钮（整行点击进K线）
          List({ space: 8 }) {
            ForEach(this.memberQuotes, (q: StockQuote) => {
              ListItem() {
                Row() {
                  Column() {
                    Text(q.stockName)
                      .fontSize(15)
                      .fontWeight(FontWeight.Medium)
                      .fontColor('#222222')
                    Text(q.stockCode)
                      .fontSize(11)
                      .fontColor('#999999')
                      .margin({ top: 2 })
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  Text(q.currentPrice.toFixed(2))
                    .fontSize(15)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(this.changeColor(q.changePercent))
                  Text(FormatUtil.signedPercent(q.changePercent))
                    .fontSize(12)
                    .fontColor(this.changeColor(q.changePercent))
                    .width(64)
                    .textAlign(TextAlign.End)
                    .margin({ left: 8 })
                  Text('移除')
                    .fontSize(12)
                    .fontColor('#E64340')
                    .padding({ left: 12 })
                    .onClick(() => {
                      this.removeMember(q.stockCode);
                    })
                }
                .width('100%')
                .padding({ left: 14, right: 14, top: 12, bottom: 12 })
                .borderRadius(8)
                .backgroundColor(Color.White)
                .alignItems(VerticalAlign.Center)
                .onClick(() => {
                  this.goKLine(q.stockCode);
                })
              }
            }, (q: StockQuote) => q.stockCode + '|' + q.currentPrice.toFixed(2) + '|' + q.changePercent.toFixed(2))
          }
          .layoutWeight(1)
          .width('100%')
          .padding({ left: 16, right: 16, top: 12 })
          .scrollBar(BarState.Off)
        }
      }
      .width('100%')
      .height('100%')

      // 悬浮添加按钮：进入选股页添加成员
      Text('+')
        .fontSize(26)
        .fontColor(Color.White)
        .textAlign(TextAlign.Center)
        .width(52)
        .height(52)
        .backgroundColor('#2A5CAA')
        .borderRadius(26)
        .margin({ right: 16, bottom: 24 })
        .onClick(() => {
          this.goAddMember();
        })
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#F5F6F8')
  }
}
