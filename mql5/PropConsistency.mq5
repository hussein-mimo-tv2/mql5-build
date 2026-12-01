//+------------------------------------------------------------------+
//|                                          PropConsistency.mq5      |
//|  Prop-firm CONSISTENCY-RULE monitor (indicator, read-only)         |
//|                                                                    |
//|  What it does:                                                     |
//|   Many prop firms fail a trader when ONE day makes too much of     |
//|   the total profit (the "consistency rule", typically 30-40%).     |
//|   MetaTrader shows one balance number; it never tells you which    |
//|   day carries the account. This indicator reads your deal          |
//|   history and shows, per day: net result, total profit of          |
//|   profitable days, best day, and the best day's share of total     |
//|   profit - with OK / WARN / BREACH status.                         |
//|                                                                    |
//|  What it does NOT do:                                              |
//|   It never opens, modifies or closes any trade. It contains no     |
//|   strategy, no signals and no profit promise. Past results do      |
//|   not predict future results.                                      |
//|                                                                    |
//|  Formula (shown on the panel):                                     |
//|   daily net = sum of deal profit + swap + commission + fee for     |
//|   that server day (BUY/SELL deals only; deposits and withdrawals   |
//|   are excluded). total profit = sum of profitable days only.       |
//|   best-day share = best day net / total profit.                    |
//|                                                                    |
//|  Strategy Tester: account history is empty in the Tester, so      |
//|  the indicator shows clearly-marked synthetic DEMO days there      |
//|  so a buyer can see the panel work in visual mode.                 |
//+------------------------------------------------------------------+
#property copyright "Hussein Mimo TV"
#property link      "https://www.mql5.com"
#property version   "1.00"
#property description "Prop-firm consistency-rule monitor: best-day share of total profit, per-day table, alerts. Read-only."
#property indicator_chart_window
#property strict

//--- inputs
input group "=== Consistency rule ==="
input double InpWarnPct      = 30.0;  // WARN when best-day share reaches this %
input double InpBreachPct    = 40.0;  // BREACH when best-day share reaches this %
input int    InpDaysBack     = 30;    // Days of history to show
input int    InpMaxRows      = 10;    // Day rows shown on the panel

input group "=== Panel ==="
input ENUM_BASE_CORNER InpCorner = CORNER_LEFT_UPPER;
input int    InpXOffset     = 10;
input int    InpYOffset     = 20;
input int    InpFontSize    = 10;
input color  InpBgColor     = C'28,28,34';
input color  InpTextColor   = clrWhite;
input color  InpGoodColor   = clrLimeGreen;
input color  InpWarnColor   = clrOrange;
input color  InpBadColor    = clrRed;

#define PREFIX "PC_"
#define ROW_H  16
#define PANEL_W 300

//--- state
datetime g_days[];      // day start (server time), newest first
double   g_dayNet[];    // net result per day
double   g_totalProfit = 0.0;   // sum of profitable days
double   g_netTotal    = 0.0;   // sum of all days
double   g_bestDay     = 0.0;
datetime g_bestDayTime = 0;
double   g_bestShare   = 0.0;   // percent
int      g_status      = 0;     // 0 OK, 1 WARN, 2 BREACH
int      g_lastAlertState = -1;
bool     g_demo        = false;

//+------------------------------------------------------------------+
//| Day start (midnight server time) for a timestamp                 |
//+------------------------------------------------------------------+
datetime DayStart(datetime t)
{
   MqlDateTime st;
   TimeToStruct(t, st);
   st.hour = 0; st.min = 0; st.sec = 0;
   return StructToTime(st);
}

//+------------------------------------------------------------------+
//| Add one deal result to its day bucket                            |
//+------------------------------------------------------------------+
void AddToDay(datetime day, double value)
{
   for(int i = 0; i < ArraySize(g_days); i++)
   {
      if(g_days[i] == day)
      {
         g_dayNet[i] += value;
         return;
      }
   }
   int n = ArraySize(g_days);
   ArrayResize(g_days, n + 1);
   ArrayResize(g_dayNet, n + 1);
   g_days[n] = day;
   g_dayNet[n] = value;
}

//+------------------------------------------------------------------+
//| Sort days newest first (simple bubble sort, few rows)            |
//+------------------------------------------------------------------+
void SortDaysDesc()
{
   int n = ArraySize(g_days);
   for(int i = 0; i < n - 1; i++)
      for(int j = i + 1; j < n; j++)
         if(g_days[j] > g_days[i])
         {
            datetime td = g_days[i]; g_days[i] = g_days[j]; g_days[j] = td;
            double   tv = g_dayNet[i]; g_dayNet[i] = g_dayNet[j]; g_dayNet[j] = tv;
         }
}

//+------------------------------------------------------------------+
//| Rebuild all statistics from deal history                         |
//+------------------------------------------------------------------+
void RefreshStats()
{
   ArrayFree(g_days);
   ArrayFree(g_dayNet);
   g_totalProfit = 0.0;
   g_netTotal = 0.0;
   g_bestDay = 0.0;
   g_bestDayTime = 0;
   g_bestShare = 0.0;
   g_demo = false;

   //--- Strategy Tester has no account history: show marked demo data
   if((bool)MQL5InfoInteger(MQL5_TESTER))
   {
      g_demo = true;
      datetime today = DayStart(TimeCurrent());
      // Deterministic demo days (fixed values, clearly synthetic)
      double demoNet[10] = { 120.0, -45.0, 210.0, 35.0, -80.0, 95.0, 150.0, -20.0, 60.0, 310.0 };
      for(int i = 0; i < 10; i++)
         AddToDay(today - i * 86400, demoNet[i]);
   }
   else
   {
      datetime from = TimeCurrent() - (datetime)InpDaysBack * 86400;
      if(!HistorySelect(from, TimeCurrent()))
      {
         Print("PropConsistency: HistorySelect failed, error ", GetLastError());
         return;
      }
      int total = HistoryDealsTotal();
      for(int i = 0; i < total; i++)
      {
         ulong ticket = HistoryDealGetTicket(i);
         if(ticket == 0)
            continue;
         long type = HistoryDealGetInteger(ticket, DEAL_TYPE);
         if(type != DEAL_TYPE_BUY && type != DEAL_TYPE_SELL)
            continue; // skip deposits / withdrawals / balance ops
         datetime t = (datetime)HistoryDealGetInteger(ticket, DEAL_TIME);
         double v = HistoryDealGetDouble(ticket, DEAL_PROFIT)
                  + HistoryDealGetDouble(ticket, DEAL_SWAP)
                  + HistoryDealGetDouble(ticket, DEAL_COMMISSION)
                  + HistoryDealGetDouble(ticket, DEAL_FEE);
         AddToDay(DayStart(t), v);
      }
   }

   SortDaysDesc();

   int n = ArraySize(g_days);
   for(int i = 0; i < n; i++)
   {
      g_netTotal += g_dayNet[i];
      if(g_dayNet[i] > 0)
         g_totalProfit += g_dayNet[i];
      if(g_dayNet[i] > g_bestDay)
      {
         g_bestDay = g_dayNet[i];
         g_bestDayTime = g_days[i];
      }
   }
   if(g_totalProfit > 0)
      g_bestShare = g_bestDay / g_totalProfit * 100.0;

   if(g_bestShare >= InpBreachPct)
      g_status = 2;
   else if(g_bestShare >= InpWarnPct)
      g_status = 1;
   else
      g_status = 0;
}

//+------------------------------------------------------------------+
//| Small label helper                                               |
//+------------------------------------------------------------------+
void Label(const string name, const string text, int x, int y, color clr, int size = 0)
{
   if(ObjectFind(0, name) < 0)
      ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0);
   ObjectSetInteger(0, name, OBJPROP_CORNER, InpCorner);
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, size > 0 ? size : InpFontSize);
   ObjectSetString(0, name, OBJPROP_FONT, "Consolas");
   ObjectSetString(0, name, OBJPROP_TEXT, text);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
}

//+------------------------------------------------------------------+
//| Draw the panel                                                   |
//+------------------------------------------------------------------+
void DrawPanel()
{
   int rows = MathMin(ArraySize(g_days), InpMaxRows);
   int height = (rows + 6) * ROW_H + 14;

   string bg = PREFIX + "BG";
   if(ObjectFind(0, bg) < 0)
      ObjectCreate(0, bg, OBJ_RECTANGLE_LABEL, 0, 0, 0);
   ObjectSetInteger(0, bg, OBJPROP_CORNER, InpCorner);
   ObjectSetInteger(0, bg, OBJPROP_XDISTANCE, InpXOffset - 6);
   ObjectSetInteger(0, bg, OBJPROP_YDISTANCE, InpYOffset - 6);
   ObjectSetInteger(0, bg, OBJPROP_XSIZE, PANEL_W);
   ObjectSetInteger(0, bg, OBJPROP_YSIZE, height);
   ObjectSetInteger(0, bg, OBJPROP_BGCOLOR, InpBgColor);
   ObjectSetInteger(0, bg, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, bg, OBJPROP_COLOR, clrGray);
   ObjectSetInteger(0, bg, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, bg, OBJPROP_HIDDEN, true);

   int y = InpYOffset;
   Label(PREFIX + "TITLE", "PROP CONSISTENCY MONITOR", InpXOffset, y, InpTextColor);
   y += ROW_H;
   if(g_demo)
   {
      Label(PREFIX + "DEMO", "DEMO DATA - Strategy Tester only", InpXOffset, y, InpWarnColor);
      y += ROW_H;
   }

   string cur = AccountInfoString(ACCOUNT_CURRENCY);
   string statusText = (g_status == 2) ? "BREACH" : (g_status == 1) ? "WARN" : "OK";
   color statusColor = (g_status == 2) ? InpBadColor : (g_status == 1) ? InpWarnColor : InpGoodColor;
   Label(PREFIX + "STATUS", "Status: " + statusText + "   Best-day share: " + DoubleToString(g_bestShare, 1) + "%",
         InpXOffset, y, statusColor);
   y += ROW_H;
   Label(PREFIX + "TOTAL", "Profitable-days total: " + DoubleToString(g_totalProfit, 2) + " " + cur
         + "   Net: " + DoubleToString(g_netTotal, 2) + " " + cur, InpXOffset, y, InpTextColor);
   y += ROW_H;
   Label(PREFIX + "BEST", (ArraySize(g_days) == 0)
         ? "Best day: no closed trades in this period"
         : "Best day: " + TimeToString(g_bestDayTime, TIME_DATE) + "  +" +
           DoubleToString(g_bestDay, 2) + " " + cur, InpXOffset, y, InpTextColor);
   y += ROW_H;
   Label(PREFIX + "HEAD", "Day          Net (" + cur + ")", InpXOffset, y, clrSilver);
   y += ROW_H;

   for(int i = 0; i < rows; i++)
   {
      string line = TimeToString(g_days[i], TIME_DATE) + "  " +
                    DoubleToString(g_dayNet[i], 2);
      color c = (g_dayNet[i] >= 0) ? InpGoodColor : InpBadColor;
      Label(PREFIX + "ROW" + IntegerToString(i), line, InpXOffset, y, c);
      y += ROW_H;
   }
}

//+------------------------------------------------------------------+
//| Alert once per state change                                      |
//+------------------------------------------------------------------+
void MaybeAlert()
{
   if(g_status != g_lastAlertState)
   {
      g_lastAlertState = g_status;
      if(g_status == 2)
         Alert("PropConsistency: BREACH - best day is ", DoubleToString(g_bestShare, 1),
               "% of total profit (limit ", DoubleToString(InpBreachPct, 1), "%)");
      else if(g_status == 1)
         Alert("PropConsistency: WARN - best day is ", DoubleToString(g_bestShare, 1),
               "% of total profit (warn ", DoubleToString(InpWarnPct, 1), "%)");
   }
}

//+------------------------------------------------------------------+
//| Expert initialization                                            |
//+------------------------------------------------------------------+
int OnInit()
{
   EventSetTimer(10);
   RefreshStats();
   DrawPanel();
   MaybeAlert();
   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
//| Expert deinitialization                                          |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   EventKillTimer();
   ObjectsDeleteAll(0, PREFIX, 0, -1);
}

//+------------------------------------------------------------------+
//| Indicator calculation                                            |
//+------------------------------------------------------------------+
int OnCalculate(const int rates_total,
                const int prev_calculated,
                const datetime &time[],
                const double &open[],
                const double &high[],
                const double &low[],
                const double &close[],
                const long &tick_volume[],
                const long &volume[],
                const int &spread[])
{
   RefreshStats();
   DrawPanel();
   MaybeAlert();
   return rates_total;
}

//+------------------------------------------------------------------+
//| Timer: refresh every 10 seconds                                  |
//+------------------------------------------------------------------+
void OnTimer()
{
   RefreshStats();
   DrawPanel();
   MaybeAlert();
}
//+------------------------------------------------------------------+
