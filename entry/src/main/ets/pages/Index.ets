/**
 * @file Index.ets
 * @description 应用首页（@Entry）。三个底部页签：自选（指数横幅 +
 * 分组切换 + 自选列表）、分组（分组涨跌统计概览）、提醒（规则与
 * 触发记录摘要 + 新建/管理入口）。通过 @StorageLink 监听
 * pendingStockCode 实现通知/桌面卡片点击后的待跳转代码分发。
 * @author 鸿股通开发团队
 * @date 2026-11-28
 */

import { StockQuote } from '../model/StockQuote';
import { GroupStats, GroupStatsResult, StockGroup } from '../model/StockGroup';
import { FormatUtil } from '../utils/FormatUtil';
import { QuoteService } from '../service/QuoteService';
import { GroupService } from '../service/GroupService';
import { AlertEngine } from '../service/AlertEngine';
import { QuoteCard } from '../components/QuoteCard';
import { KLinePageParams } from './KLinePage';
import { GroupDetailPageParams } from './GroupDetailPage';
import { StockPickPageParams } from './StockPickPage';
import { AlertRuleEditParams } from './AlertRuleEditPage';

/**
 * 首页：自选（指数横幅+分组切换+自选列表）/ 分组概览 / 提醒入口，三个底部页签。
 *
 * 数据订阅：QuoteService（行情刷新）+ GroupService（分组变更）+
 * AlertEngine（规则/历史变更）；生命周期内注册、销毁时注销。
 * 跳转分发：EntryAbility 将通知/卡片点击的代码写入 AppStorage
 * 'pendingStockCode'，本页 @Watch 监听变化后统一跳转 K线页。
 */
@Entry
@Component
struct Index {
  /** 当前页签（0 自选 / 1 分组 / 2 提醒） */
  @State currentTab: number = 0;
  /** 四大指数行情（指数横幅数据） */
  @State indexQuotes: StockQuote[] = [];
  /** 全部分组 */
  @State groups: StockGroup[] = [];
  /** 各分组涨跌统计（与 groups 顺序一致） */
  @State groupStats: GroupStatsResult[] = [];
  /** 当前选中的分组 ID */
  @State currentGroupId: string = '';
  /** 当前分组的自选行情列表 */
  @State watchQuotes: StockQuote[] = [];
  /** 提醒规则数量（提醒页签摘要） */
  @State ruleCount: number = 0;
  /** 触发历史数量（提醒页签摘要） */
  @State historyCount: number = 0;
  /** 最新一条触发记录文本（提醒页签摘要） */
  @State latestHistoryText: string = '';
  /** 通知/卡片点击待跳转的股票代码（AppStorage 双向绑定） */
  @StorageLink('pendingStockCode') @Watch('onPendingCodeChange') pendingStockCode: string = '';
  /** 行情刷新回调（QuoteService 通知入口） */
  private quoteListener = (quotes: StockQuote[]): void => {
    this.onQuotes(quotes);
  };
  /** 分组数据变更回调 */
  private groupListener = (): void => {
    this.refreshGroups();
  };
  /** 规则/历史变更回调 */
  private alertListener = (): void => {
    this.refreshAlertBrief();
  };

  /**
   * 页面挂载：初始化分组/提醒摘要，注册三项服务订阅，
   * 并以 QuoteService 当前快照立即渲染首屏。
   */
  aboutToAppear(): void {
    this.refreshGroups();
    this.refreshAlertBrief();
    QuoteService.getInstance().addListener(this.quoteListener);
    GroupService.getInstance().subscribe(this.groupListener);
    AlertEngine.getInstance().subscribe(this.alertListener);
    // 首屏立即渲染当前快照，无需等待下一次行情刷新
    this.onQuotes(QuoteService.getInstance().snapshot());
  }

  /**
   * 页面卸载：注销三项服务订阅，防止内存泄漏与无效刷新。
   */
  aboutToDisappear(): void {
    QuoteService.getInstance().removeListener(this.quoteListener);
    GroupService.getInstance().unsubscribe(this.groupListener);
    AlertEngine.getInstance().unsubscribe(this.alertListener);
  }

  /**
   * 页面重新显示（从其他页面返回）：检查待跳转代码。
   */
  onPageShow(): void {
    this.checkPending();
  }

  /**
   * 应用前台时收到通知/卡片跳转 want（pendingStockCode 变化），立即跳转。
   */
  private onPendingCodeChange(): void {
    this.checkPending();
  }

  /**
   * 通知/卡片点击跳转（任意代码均可进入K线页）。
   * 消费后立即清空 pendingStockCode 防止重复跳转。
   */
  private checkPending(): void {
    const code = this.pendingStockCode;
    if (code.length === 0) {
      return;
    }
    this.pendingStockCode = '';
    this.getUIContext().getRouter().pushUrl({
      url: 'pages/KLinePage',
      params: new KLinePageParams(code)
    }).catch(() => {
    });
  }

  /**
   * 刷新分组列表：当前选中分组被删除时回退到第一个分组，
   * 随后重建分组统计与自选行情。
   */
  private refreshGroups(): void {
    const groups = GroupService.getInstance().getGroups();
    this.groups = groups;
    if (groups.length === 0) {
      // 无分组：清空派生状态
      this.currentGroupId = '';
      this.groupStats = [];
      this.watchQuotes = [];
      return;
    }
    // 当前选中分组仍存在则保留，否则回退到第一个
    let found = false;
    for (let i = 0; i < groups.length; i++) {
      if (groups[i].id === this.currentGroupId) {
        found = true;
        break;
      }
    }
    if (!found) {
      this.currentGroupId = groups[0].id;
    }
    this.rebuildGroupStats();
    this.refreshWatchQuotes();
  }

  /**
   * 重建全部分组的涨跌统计（数量/均值/涨跌家数）。
   */
  private rebuildGroupStats(): void {
    const qs = QuoteService.getInstance();
    const stats: GroupStatsResult[] = [];
    for (let i = 0; i < this.groups.length; i++) {
      // 汇总该分组的全部行情
      const quotes: StockQuote[] = [];
      const codes = this.groups[i].stockCodes;
      for (let j = 0; j < codes.length; j++) {
        const q = qs.getQuote(codes[j]);
        if (q !== null) {
          quotes.push(q);
        }
      }
      stats.push(GroupStats.compute(quotes));
    }
    this.groupStats = stats;
  }

  /**
   * 刷新当前分组的自选行情列表。
   */
  private refreshWatchQuotes(): void {
    const qs = QuoteService.getInstance();
    const quotes: StockQuote[] = [];
    for (let i = 0; i < this.groups.length; i++) {
      if (this.groups[i].id === this.currentGroupId) {
        const codes = this.groups[i].stockCodes;
        for (let j = 0; j < codes.length; j++) {
          const q = qs.getQuote(codes[j]);
          if (q !== null) {
            quotes.push(q);
          }
        }
        break;
      }
    }
    this.watchQuotes = quotes;
  }

  /**
   * 刷新提醒摘要（规则数、触发记录数、最新触发文本）。
   */
  private refreshAlertBrief(): void {
    const engine = AlertEngine.getInstance();
    this.ruleCount = engine.getRules().length;
    const history = engine.getHistory();
    this.historyCount = history.length;
    if (history.length > 0) {
      this.latestHistoryText = history[0].ruleName + '：' + history[0].message;
    } else {
      this.latestHistoryText = '';
    }
  }

  /**
   * 行情刷新处理：提取指数行情更新横幅，并同步分组统计与自选列表。
   *
   * @param quotes QuoteService 推送的最新一批行情
   */
  private onQuotes(quotes: StockQuote[]): void {
    const indices: StockQuote[] = [];
    for (let i = 0; i < quotes.length; i++) {
      if (quotes[i].isIndex) {
        indices.push(quotes[i]);
      }
    }
    this.indexQuotes = indices;
    this.rebuildGroupStats();
    this.refreshWatchQuotes();
  }

  /**
   * 切换当前分组（重复选择时忽略）。
   *
   * @param id 分组 ID
   */
  private selectGroup(id: string): void {
    if (this.currentGroupId === id) {
      return;
    }
    this.currentGroupId = id;
    this.refreshWatchQuotes();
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
   * 分组药丸是否选中。
   *
   * @param id 分组 ID
   * @returns 选中返回 true
   */
  private pillSelected(id: string): boolean {
    return this.currentGroupId === id;
  }

  /**
   * 分组药丸的键生成辅助（选中态变化时强制 ForEach 刷新样式）。
   *
   * @param id 分组 ID
   * @returns 键片段（'1' 选中 / '0' 未选中）
   */
  private pillKey(id: string): string {
    return this.currentGroupId === id ? '1' : '0';
  }

  /**
   * 分组统计：成员数量文本。
   *
   * @param idx 分组下标（与 groups 对齐）
   * @returns 如 '5只'
   */
  private statCount(idx: number): string {
    if (idx >= this.groupStats.length) {
      return '0只';
    }
    return this.groupStats[idx].count + '只';
  }

  /**
   * 分组统计：平均涨跌幅数值。
   *
   * @param idx 分组下标
   * @returns 平均涨跌幅（越界返回 0）
   */
  private statAvgOf(idx: number): number {
    if (idx >= this.groupStats.length) {
      return 0;
    }
    return this.groupStats[idx].avgChangePercent;
  }

  /**
   * 分组统计：平均涨跌幅文本（带符号百分比）。
   *
   * @param idx 分组下标
   * @returns 如 '+1.25%'
   */
  private statAvgText(idx: number): string {
    if (idx >= this.groupStats.length) {
      return '--';
    }
    return FormatUtil.signedPercent(this.groupStats[idx].avgChangePercent);
  }

  /**
   * 分组统计：上涨家数文本。
   *
   * @param idx 分组下标
   * @returns 如 '3家'
   */
  private statUpText(idx: number): string {
    if (idx >= this.groupStats.length) {
      return '0家';
    }
    return this.groupStats[idx].upCount + '家';
  }

  /**
   * 分组统计：下跌家数文本。
   *
   * @param idx 分组下标
   * @returns 如 '2家'
   */
  private statDownText(idx: number): string {
    if (idx >= this.groupStats.length) {
      return '0家';
    }
    return this.groupStats[idx].downCount + '家';
  }

  /**
   * 分组统计卡片键后缀（统计值变化时强制 ForEach 刷新）。
   *
   * @param idx 分组下标
   * @returns 统计值拼接的键片段
   */
  private statKeySuffix(idx: number): string {
    if (idx >= this.groupStats.length) {
      return 'none';
    }
    const s = this.groupStats[idx];
    return s.count + ',' + s.avgChangePercent.toFixed(2) + ',' + s.upCount + ',' + s.downCount;
  }

  /**
   * 底部页签文本色（选中主题蓝，未选中灰）。
   *
   * @param tab 页签下标
   * @returns 十六进制颜色字符串
   */
  private tabColor(tab: number): string {
    return this.currentTab === tab ? '#2A5CAA' : '#888888';
  }

  /**
   * 底部页签字重（选中加粗）。
   *
   * @param tab 页签下标
   * @returns 字重
   */
  private tabWeight(tab: number): FontWeight {
    return this.currentTab === tab ? FontWeight.Bold : FontWeight.Normal;
  }

  /**
   * 底部页签背景色（选中浅蓝，未选中浅灰）。
   *
   * @param tab 页签下标
   * @returns 资源色
   */
  private tabBg(tab: number): ResourceColor {
    return this.currentTab === tab ? '#EBF0FA' : '#F5F6F8';
  }

  /**
   * 跳转K线页。
   *
   * @param code 股票/指数代码
   */
  private goKLine(code: string): void {
    this.getUIContext().getRouter().pushUrl({
      url: 'pages/KLinePage',
      params: new KLinePageParams(code)
    }).catch(() => {
    });
  }

  /**
   * 跳转分组管理页。
   */
  private goGroupManage(): void {
    this.getUIContext().getRouter().pushUrl({ url: 'pages/GroupManagePage' }).catch(() => {
    });
  }

  /**
   * 跳转分组详情页。
   *
   * @param groupId 分组 ID
   */
  private goGroupDetail(groupId: string): void {
    this.getUIContext().getRouter().pushUrl({
      url: 'pages/GroupDetailPage',
      params: new GroupDetailPageParams(groupId)
    }).catch(() => {
    });
  }

  /**
   * 跳转选股页（向当前分组添加成员）。
   */
  private goStockPick(): void {
    this.getUIContext().getRouter().pushUrl({
      url: 'pages/StockPickPage',
      params: new StockPickPageParams(this.currentGroupId)
    }).catch(() => {
    });
  }

  /**
   * 跳转提醒中心页。
   */
  private goAlertCenter(): void {
    this.getUIContext().getRouter().pushUrl({ url: 'pages/AlertCenterPage' }).catch(() => {
    });
  }

  /**
   * 跳转新建提醒页（空规则）。
   */
  private goNewAlert(): void {
    this.getUIContext().getRouter().pushUrl({
      url: 'pages/AlertRuleEditPage',
      params: new AlertRuleEditParams('', '')
    }).catch(() => {
    });
  }

  /**
   * 顶部标题栏：应用名 + 提醒入口。
   */
  @Builder
  Header() {
    Row() {
      Text('鸿股通')
        .fontSize(22)
        .fontWeight(FontWeight.Bold)
        .fontColor('#222222')
      Blank()
      Text('提醒')
        .fontSize(13)
        .fontColor('#2A5CAA')
        .padding({ left: 8, right: 8, top: 4, bottom: 4 })
        .onClick(() => {
          this.goAlertCenter();
        })
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 12, bottom: 8 })
  }

  /**
   * 指数横幅：横向滚动的指数卡片（名称/点位/涨跌幅），点击进入K线。
   */
  @Builder
  IndexBanner() {
    Scroll() {
      Row({ space: 8 }) {
        ForEach(this.indexQuotes, (q: StockQuote) => {
          Column() {
            Text(q.stockName)
              .fontSize(11)
              .fontColor('#666666')
            Text(q.currentPrice.toFixed(2))
              .fontSize(14)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.changeColor(q.changePercent))
              .margin({ top: 2 })
            Text(FormatUtil.signedPercent(q.changePercent))
              .fontSize(11)
              .fontColor(this.changeColor(q.changePercent))
              .margin({ top: 1 })
          }
          .alignItems(HorizontalAlign.Center)
          .padding({ left: 12, right: 12, top: 8, bottom: 8 })
          .backgroundColor(Color.White)
          .borderRadius(8)
          .onClick(() => {
            this.goKLine(q.stockCode);
          })
        }, (q: StockQuote) => q.stockCode + '|' + q.currentPrice.toFixed(2) + '|' + q.changePercent.toFixed(2))
      }
      .padding({ left: 12, right: 12 })
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .width('100%')
  }

  /**
   * 分组切换药丸：横向滚动的分组标签 + "管理"入口。
   */
  @Builder
  GroupPills() {
    Scroll() {
      Row({ space: 8 }) {
        ForEach(this.groups, (g: StockGroup) => {
          Text(g.name)
            .fontSize(13)
            .fontColor(this.pillSelected(g.id) ? Color.White : '#444444')
            .backgroundColor(this.pillSelected(g.id) ? '#2A5CAA' : Color.White)
            .padding({ left: 14, right: 14, top: 6, bottom: 6 })
            .borderRadius(16)
            .onClick(() => {
              this.selectGroup(g.id);
            })
        }, (g: StockGroup) => g.id + '|' + g.name + '|' + this.pillKey(g.id))
        Text('管理')
          .fontSize(13)
          .fontColor('#2A5CAA')
          .backgroundColor(Color.White)
          .padding({ left: 14, right: 14, top: 6, bottom: 6 })
          .borderRadius(16)
          .onClick(() => {
            this.goGroupManage();
          })
      }
      .padding({ left: 12, right: 12 })
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .width('100%')
    .margin({ top: 8, bottom: 8 })
  }

  /**
   * 自选页签：指数横幅 + 分组药丸 + 自选列表（空态引导添加）。
   */
  @Builder
  WatchTab() {
    Column() {
      this.IndexBanner()
      this.GroupPills()
      if (this.watchQuotes.length === 0) {
        // 空态：引导用户点击悬浮按钮添加自选
        Column() {
          Text('暂无自选股')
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
        List({ space: 8 }) {
          ForEach(this.watchQuotes, (q: StockQuote) => {
            ListItem() {
              QuoteCard({
                quote: q,
                onCardClick: () => {
                  this.goKLine(q.stockCode);
                }
              })
            }
          }, (q: StockQuote) => q.stockCode + '|' + q.currentPrice.toFixed(2) + '|' + q.changePercent.toFixed(2))
        }
        .layoutWeight(1)
        .width('100%')
        .padding({ left: 12, right: 12 })
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
      }
    }
    .width('100%')
    .layoutWeight(1)
  }

  /**
   * 分组页签：分组涨跌统计卡片列表（数量/平均涨跌/上涨家数/下跌家数）。
   */
  @Builder
  GroupTab() {
    Column() {
      Row() {
        Text('我的分组')
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor('#222222')
        Blank()
        Text('组间对比')
          .fontSize(13)
          .fontColor('#2A5CAA')
          .onClick(() => {
            this.goGroupManage();
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 12, bottom: 8 })

      if (this.groups.length === 0) {
        // 空态：引导前往分组管理
        Column() {
          Text('还没有分组')
            .fontSize(14)
            .fontColor('#999999')
          Text('点击"组间对比"前往管理')
            .fontSize(12)
            .fontColor('#BBBBBB')
            .margin({ top: 4 })
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        List({ space: 10 }) {
          ForEach(this.groups, (g: StockGroup, idx: number) => {
            ListItem() {
              // 单个分组统计卡片：头部名称+数量，三列统计 + 详情入口
              Column() {
                Row() {
                  Text(g.name)
                    .fontSize(16)
                    .fontWeight(FontWeight.Bold)
                    .fontColor('#222222')
                  Blank()
                  Text(this.statCount(idx))
                    .fontSize(12)
                    .fontColor('#999999')
                    .margin({ right: 12 })
                }
                .width('100%')

                Row({ space: 20 }) {
                  Column() {
                    Text('平均涨跌')
                      .fontSize(11)
                      .fontColor('#999999')
                    Text(this.statAvgText(idx))
                      .fontSize(16)
                      .fontWeight(FontWeight.Bold)
                      .fontColor(this.changeColor(this.statAvgOf(idx)))
                      .margin({ top: 3 })
                  }
                  .alignItems(HorizontalAlign.Start)
                  Column() {
                    Text('上涨')
                      .fontSize(11)
                      .fontColor('#999999')
                    Text(this.statUpText(idx))
                      .fontSize(16)
                      .fontWeight(FontWeight.Bold)
                      .fontColor('#E64340')
                      .margin({ top: 3 })
                  }
                  .alignItems(HorizontalAlign.Start)
                  Column() {
                    Text('下跌')
                      .fontSize(11)
                      .fontColor('#999999')
                    Text(this.statDownText(idx))
                      .fontSize(16)
                      .fontWeight(FontWeight.Bold)
                      .fontColor('#0A9C56')
                      .margin({ top: 3 })
                  }
                  .alignItems(HorizontalAlign.Start)
                  Blank()
                  Text('详情 >')
                    .fontSize(12)
                    .fontColor('#2A5CAA')
                }
                .width('100%')
                .margin({ top: 12 })
                .alignItems(VerticalAlign.Bottom)
              }
              .width('100%')
              .padding(14)
              .borderRadius(10)
              .backgroundColor(Color.White)
              .onClick(() => {
                this.goGroupDetail(g.id);
              })
            }
          }, (g: StockGroup, idx: number) => idx + '|' + g.id + '|' + g.name + '|' + this.statKeySuffix(idx))
        }
        .layoutWeight(1)
        .width('100%')
        .padding({ left: 12, right: 12 })
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
      }
    }
    .width('100%')
    .layoutWeight(1)
  }

  /**
   * 提醒页签：新建/管理入口 + 规则与触发记录摘要卡片。
   */
  @Builder
  AlertTab() {
    Column() {
      Row() {
        Text('价格提醒')
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor('#222222')
        Blank()
        Text('提醒中心')
          .fontSize(13)
          .fontColor('#2A5CAA')
          .onClick(() => {
            this.goAlertCenter();
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 12, bottom: 8 })

      // 主操作区：新建提醒（主按钮）+ 提醒中心（描边按钮）
      Column() {
        Button('新建提醒')
          .width('100%')
          .height(44)
          .fontSize(15)
          .backgroundColor('#2A5CAA')
          .onClick(() => {
            this.goNewAlert();
          })
        Button('提醒中心')
          .width('100%')
          .height(44)
          .fontSize(15)
          .backgroundColor(Color.White)
          .fontColor('#2A5CAA')
          .border({ width: 1, color: '#2A5CAA' })
          .margin({ top: 10 })
          .onClick(() => {
            this.goAlertCenter();
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16 })

      // 摘要卡片：规则数 / 触发记录数 / 最新触发文本
      Column() {
        Row() {
          Text('提醒规则')
            .fontSize(13)
            .fontColor('#999999')
          Blank()
          Text(this.ruleCount > 0 ? this.ruleCount + ' 条' : '暂无')
            .fontSize(13)
            .fontColor('#666666')
        }
        .width('100%')

        Row() {
          Text('触发记录')
            .fontSize(13)
            .fontColor('#999999')
          Blank()
          Text(this.historyCount > 0 ? this.historyCount + ' 条' : '暂无')
            .fontSize(13)
            .fontColor('#666666')
        }
        .width('100%')
        .margin({ top: 8 })

        if (this.latestHistoryText.length > 0) {
          Text(this.latestHistoryText)
            .fontSize(12)
            .fontColor('#888888')
            .margin({ top: 8 })
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
      }
      .width('100%')
      .padding(14)
      .borderRadius(10)
      .backgroundColor(Color.White)
      .margin({ top: 12, left: 16, right: 16 })

      Blank()
    }
    .width('100%')
    .layoutWeight(1)
  }

  /**
   * 底部页签栏：自选 / 分组 / 提醒 三段式切换。
   */
  @Builder
  BottomBar() {
    Row() {
      Text('自选')
        .fontSize(15)
        .fontWeight(this.tabWeight(0))
        .fontColor(this.tabColor(0))
        .backgroundColor(this.tabBg(0))
        .padding({ left: 22, right: 22, top: 8, bottom: 8 })
        .borderRadius(18)
        .onClick(() => {
          this.currentTab = 0;
        })
      Text('分组')
        .fontSize(15)
        .fontWeight(this.tabWeight(1))
        .fontColor(this.tabColor(1))
        .backgroundColor(this.tabBg(1))
        .padding({ left: 22, right: 22, top: 8, bottom: 8 })
        .borderRadius(18)
        .onClick(() => {
          this.currentTab = 1;
        })
      Text('提醒')
        .fontSize(15)
        .fontWeight(this.tabWeight(2))
        .fontColor(this.tabColor(2))
        .backgroundColor(this.tabBg(2))
        .padding({ left: 22, right: 22, top: 8, bottom: 8 })
        .borderRadius(18)
        .onClick(() => {
          this.currentTab = 2;
        })
    }
    .width('100%')
    .height(56)
    .backgroundColor(Color.White)
    .justifyContent(FlexAlign.SpaceAround)
    .alignItems(VerticalAlign.Center)
  }

  /**
   * 页面骨架：标题栏 + 当前页签内容 + 底部页签栏；
   * 自选页签时叠加悬浮"+"按钮（添加自选）。
   */
  build() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      Column() {
        this.Header()
        if (this.currentTab === 0) {
          this.WatchTab()
        } else if (this.currentTab === 1) {
          this.GroupTab()
        } else {
          this.AlertTab()
        }
        this.BottomBar()
      }
      .width('100%')
      .height('100%')

      // 悬浮添加按钮：仅自选页签显示
      if (this.currentTab === 0) {
        Text('+')
          .fontSize(26)
          .fontColor(Color.White)
          .textAlign(TextAlign.Center)
          .width(52)
          .height(52)
          .backgroundColor('#2A5CAA')
          .borderRadius(26)
          .margin({ right: 16, bottom: 76 })
          .onClick(() => {
            this.goStockPick();
          })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#F5F6F8')
  }
}
