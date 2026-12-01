//+------------------------------------------------------------------+
//|                                        MACD-6E-Backtest.mq5      |
//|  MACD-histogram backtest EA for /6E (CME Euro FX)                  |
//|  Exact spec — freelance job 252959 ("Custom NinjaTrader            |
//|  Backtesting", posted 22 Nov 2026, budget $30+, 32 applicants):   |
//|   - 30-minute chart                                                |
//|   - At 19:30 EST: buy to open if the MACD histogram is above       |
//|     the 0 line, sell to open if it is below 0 (last closed bar)    |
//|   - Close the position at 07:30 EST next morning; the trade        |
//|     stays open the entire 12 hours (SL/TP can still trigger)       |
//|   - Stop loss $300, take profit $500 per contract (converted       |
//|     to price distance from the symbol tick value / tick size)      |
//|   - One trade per night, fixed 1 contract                          |
//|                                                                    |
//|  EST is derived from GMT (TimeGMT), so the 19:30 / 07:30           |
//|  triggers are exact EST on any broker. Backtest in MT5 Strategy    |
//|  Tester: symbol 6E, M30, 5 years, 1 contract.                      |
//+------------------------------------------------------------------+
#property copyright "Hussein Mimo TV"
#property version   "1.00"

#include <Trade\Trade.mqh>

CTrade trade;

input group "=== MACD ==="
input int             InpFastEMA   = 12;
input int             InpSlowEMA   = 26;
input int             InpSignalSMA = 9;
input ENUM_TIMEFRAMES InpTimeframe = PERIOD_M30;

input group "=== Session (EST, derived from GMT) ==="
input int    InpEstOffsetHours = -5;   // EST = GMT-5
input int    InpEntryHour      = 19;
input int    InpEntryMin       = 30;
input int    InpExitHour       = 7;
input int    InpExitMin        = 30;

input group "=== Risk ($ per contract) ==="
input double InpStopLossUSD   = 300.0;
input double InpTakeProfitUSD = 500.0;
input double InpLots          = 1.0;

input group "=== Other ==="
input ulong  InpMagic = 252959;

int    macdHandle = INVALID_HANDLE;
double tickValue  = 0.0;
double tickSize   = 0.0;

//+------------------------------------------------------------------+
//| Expert initialization                                            |
//+------------------------------------------------------------------+
int OnInit()
{
   trade.SetExpertMagicNumber(InpMagic);
   trade.SetDeviationInPoints(10);

   macdHandle = iMACD(_Symbol, InpTimeframe, InpFastEMA, InpSlowEMA, InpSignalSMA, PRICE_CLOSE);
   if(macdHandle == INVALID_HANDLE)
   {
      Print("Failed to create iMACD handle");
      return INIT_FAILED;
   }

   tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   tickSize  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tickValue <= 0 || tickSize <= 0)
      Print("Tick value/size not available yet for ", _Symbol, " - will retry on tick");

   Print("MACD-6E-Backtest started: magic=", InpMagic,
         " entry=", InpEntryHour, ":", InpEntryMin, " EST",
         " exit=", InpExitHour, ":", InpExitMin, " EST",
         " SL=$", InpStopLossUSD, " TP=$", InpTakeProfitUSD);
   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
//| Expert deinitialization                                          |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   if(macdHandle != INVALID_HANDLE)
      IndicatorRelease(macdHandle);
}

//+------------------------------------------------------------------+
//| Convert a server time to EST (GMT + offset)                      |
//+------------------------------------------------------------------+
datetime ToEst(datetime serverTime)
{
   long serverGmtOffset = (long)TimeCurrent() - (long)TimeGMT();
   return serverTime - serverGmtOffset + InpEstOffsetHours * 3600;
}

//+------------------------------------------------------------------+
//| Convert a USD risk amount into a price distance                  |
//+------------------------------------------------------------------+
double UsdToPrice(double usd)
{
   if(tickValue <= 0 || tickSize <= 0)
      return 0.0;
   return (usd / tickValue) * tickSize;
}

//+------------------------------------------------------------------+
//| Our open position (magic + symbol), if any                        |
//+------------------------------------------------------------------+
long OpenPositionType()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket > 0
         && PositionGetInteger(POSITION_MAGIC) == (long)InpMagic
         && PositionGetString(POSITION_SYMBOL) == _Symbol)
         return PositionGetInteger(POSITION_TYPE);
   }
   return -1;
}

void CloseOpenPosition()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket > 0
         && PositionGetInteger(POSITION_MAGIC) == (long)InpMagic
         && PositionGetString(POSITION_SYMBOL) == _Symbol)
         trade.PositionClose(ticket);
   }
}

//+------------------------------------------------------------------+
//| Tick handler: act once per new bar                                |
//+------------------------------------------------------------------+
void OnTick()
{
   if(tickValue <= 0 || tickSize <= 0)
   {
      tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
      tickSize  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
      if(tickValue <= 0 || tickSize <= 0)
         return;
   }

   static datetime lastBarTime = 0;
   datetime barTime = iTime(_Symbol, InpTimeframe, 0);
   if(barTime == lastBarTime)
      return;
   lastBarTime = barTime;

   // EST time of this bar's open
   MqlDateTime est;
   TimeToStruct(ToEst(barTime), est);

   bool isEntryBar = (est.hour == InpEntryHour && est.min == InpEntryMin);
   bool isExitBar  = (est.hour == InpExitHour && est.min == InpExitMin);
   if(!isEntryBar && !isExitBar)
      return;

   // 07:30 EST: close whatever is open - the 12 hours are up
   if(isExitBar)
   {
      CloseOpenPosition();
      return;
   }

   // 19:30 EST: open one trade from the histogram sign (last closed bar)
   if(OpenPositionType() >= 0)
      return;

   double main[], signal[];
   if(CopyBuffer(macdHandle, 0, 0, 3, main) < 3) return;
   if(CopyBuffer(macdHandle, 1, 0, 3, signal) < 3) return;

   double histLast = main[1] - signal[1];
   if(histLast == 0)
      return;

   double slDist = UsdToPrice(InpStopLossUSD);
   double tpDist = UsdToPrice(InpTakeProfitUSD);
   if(slDist <= 0 || tpDist <= 0)
      return;

   if(histLast > 0)
   {
      double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
      double sl = NormalizeDouble(ask - slDist, _Digits);
      double tp = NormalizeDouble(ask + tpDist, _Digits);
      if(!trade.Buy(InpLots, _Symbol, ask, sl, tp, "MACD-6E long"))
         Print("Buy failed: ", trade.ResultRetcodeDescription());
   }
   else
   {
      double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
      double sl = NormalizeDouble(bid + slDist, _Digits);
      double tp = NormalizeDouble(bid - tpDist, _Digits);
      if(!trade.Sell(InpLots, _Symbol, bid, sl, tp, "MACD-6E short"))
         Print("Sell failed: ", trade.ResultRetcodeDescription());
   }
}
//+------------------------------------------------------------------+
