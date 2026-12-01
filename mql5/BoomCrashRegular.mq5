//+------------------------------------------------------------------+
//|                                         BoomCrashRegular.mq5      |
//|  REGULAR-CANDLE signals for Boom / Crash synthetics (indicator)    |
//|                                                                    |
//|  What it does:                                                     |
//|   Boom and Crash indices move in long quiet stretches broken by    |
//|   sudden "spike" candles. Most signal tools fire ON the spike -    |
//|   after the move is already gone. This indicator does the          |
//|   opposite: it IGNORES spike candles completely and only marks     |
//|   regular candles that close in the trend direction.               |
//|                                                                    |
//|   - Trend filter: EMA(50) on close.                                |
//|   - Spike filter: a candle whose range is larger than              |
//|     InpSpikeAtrMult x ATR(14) is a spike and is skipped, and      |
//|     the candle right after a spike is skipped too.                 |
//|   - Signal candle: a regular candle with a body of at least       |
//|     InpMinBodyPct % of its range, closing in the trend direction.  |
//|   - Signals are drawn only on CLOSED bars, so they do not repaint.|
//|                                                                    |
//|  What it does NOT do:                                              |
//|   It never opens trades. It does not predict spikes, it does not   |
//|   guarantee any result, and it is not a strategy by itself.        |
//|   A signal is an idea to check against your own plan - nothing     |
//|   more. Past signals do not predict future results.                |
//|                                                                    |
//|  Designed for Deriv Boom / Crash synthetics (Boom 1000/500,       |
//|  Crash 1000/500). It runs on any symbol, but it was built for     |
//|  synthetics: on forex pairs the same logic simply produces         |
//|  fewer, trend-following signals. Live verification needs a         |
//|  Deriv demo account, because MetaQuotes-Demo does not carry        |
//|  Boom / Crash symbols.                                             |
//+------------------------------------------------------------------+
#property copyright "Hussein Mimo TV"
#property link      "https://www.mql5.com"
#property version   "1.00"
#property description "Regular-candle signals for Boom/Crash synthetics. Spikes are ignored, only trend-direction regular candles are marked. No trading, no promises."
#property indicator_chart_window
#property indicator_buffers 2
#property indicator_plots   2
#property indicator_type1   DRAW_ARROW
#property indicator_color1  clrLimeGreen
#property indicator_width1  2
#property indicator_label1  "Buy"
#property indicator_type2   DRAW_ARROW
#property indicator_color2  clrRed
#property indicator_width2  2
#property indicator_label2  "Sell"
#property strict

//--- inputs
input group "=== Trend and spike filters ==="
input int    InpEmaPeriod    = 50;    // EMA period (trend)
input int    InpAtrPeriod    = 14;    // ATR period (spike measure)
input double InpSpikeAtrMult = 2.5;   // Candle range above this x ATR = spike, skip it
input int    InpMinBodyPct   = 50;    // Signal candle body must be at least this % of its range

input group "=== Display and alerts ==="
input bool   InpAlerts       = false; // Alert on a new signal
input color  InpBuyColor     = clrLimeGreen;
input color  InpSellColor    = clrRed;

//--- buffers
double BuyBuffer[];
double SellBuffer[];

//--- handles
int emaHandle = INVALID_HANDLE;
int atrHandle = INVALID_HANDLE;

//+------------------------------------------------------------------+
//| Expert initialization                                            |
//+------------------------------------------------------------------+
int OnInit()
{
   emaHandle = iMA(_Symbol, PERIOD_CURRENT, InpEmaPeriod, 0, MODE_EMA, PRICE_CLOSE);
   if(emaHandle == INVALID_HANDLE)
   {
      Print("BoomCrashRegular: failed to create iMA handle");
      return INIT_FAILED;
   }
   atrHandle = iATR(_Symbol, PERIOD_CURRENT, InpAtrPeriod);
   if(atrHandle == INVALID_HANDLE)
   {
      Print("BoomCrashRegular: failed to create iATR handle");
      IndicatorRelease(emaHandle);
      return INIT_FAILED;
   }

   SetIndexBuffer(0, BuyBuffer, INDICATOR_DATA);
   SetIndexBuffer(1, SellBuffer, INDICATOR_DATA);
   PlotIndexSetInteger(0, PLOT_DRAW_TYPE, DRAW_ARROW);
   PlotIndexSetInteger(0, PLOT_ARROW, 233);          // up arrow
   PlotIndexSetInteger(0, PLOT_LINE_COLOR, InpBuyColor);
   PlotIndexSetInteger(0, PLOT_LINE_WIDTH, 2);
   PlotIndexSetDouble(0, PLOT_EMPTY_VALUE, 0.0);
   PlotIndexSetInteger(1, PLOT_DRAW_TYPE, DRAW_ARROW);
   PlotIndexSetInteger(1, PLOT_ARROW, 234);          // down arrow
   PlotIndexSetInteger(1, PLOT_LINE_COLOR, InpSellColor);
   PlotIndexSetInteger(1, PLOT_LINE_WIDTH, 2);
   PlotIndexSetDouble(1, PLOT_EMPTY_VALUE, 0.0);

   IndicatorSetString(INDICATOR_SHORTNAME, "BoomCrash Regular (" +
                      IntegerToString(InpEmaPeriod) + "," +
                      IntegerToString(InpAtrPeriod) + ")");
   IndicatorSetInteger(INDICATOR_DIGITS, _Digits);
   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
//| Expert deinitialization                                          |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   if(emaHandle != INVALID_HANDLE)
      IndicatorRelease(emaHandle);
   if(atrHandle != INVALID_HANDLE)
      IndicatorRelease(atrHandle);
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
   int need = MathMax(InpEmaPeriod, InpAtrPeriod) + 5;
   if(rates_total < need)
      return 0;

   // Only closed bars are evaluated: the last bar (rates_total-1) is forming.
   int lastClosed = rates_total - 2;
   int start = (prev_calculated == 0) ? need : prev_calculated - 1;
   if(start < need)
      start = need;
   if(start > lastClosed)
      return rates_total;

   double ema[], atr[];
   if(CopyBuffer(emaHandle, 0, 0, rates_total, ema) <= 0)
      return prev_calculated;
   if(CopyBuffer(atrHandle, 0, 0, rates_total, atr) <= 0)
      return prev_calculated;

   double pointOffset = _Point * 10.0;

   for(int i = start; i <= lastClosed; i++)
   {
      BuyBuffer[i] = 0.0;
      SellBuffer[i] = 0.0;

      double range = high[i] - low[i];
      if(range <= 0 || atr[i] <= 0)
         continue;

      // Spike filter: this candle, and the one right after a spike, are skipped.
      bool isSpike = (range > atr[i] * InpSpikeAtrMult);
      bool prevSpike = false;
      if(i > 0)
      {
         double prevRange = high[i - 1] - low[i - 1];
         if(atr[i - 1] > 0 && prevRange > atr[i - 1] * InpSpikeAtrMult)
            prevSpike = true;
      }
      if(isSpike || prevSpike)
         continue;

      // Signal candle: a real body, at least InpMinBodyPct % of the range.
      double body = MathAbs(close[i] - open[i]);
      if(body < range * InpMinBodyPct / 100.0)
         continue;

      bool upTrend = (close[i] > ema[i]);
      bool downTrend = (close[i] < ema[i]);

      if(upTrend && close[i] > open[i])
         BuyBuffer[i] = low[i] - pointOffset;
      else if(downTrend && close[i] < open[i])
         SellBuffer[i] = high[i] + pointOffset;
   }

   // Alert only on the newest closed bar, only when a fresh signal appeared.
   if(InpAlerts && lastClosed >= start)
   {
      if(BuyBuffer[lastClosed] > 0)
         Alert("BoomCrashRegular: BUY signal on ", _Symbol, " ", EnumToString(PERIOD_CURRENT));
      else if(SellBuffer[lastClosed] > 0)
         Alert("BoomCrashRegular: SELL signal on ", _Symbol, " ", EnumToString(PERIOD_CURRENT));
   }

   return rates_total;
}
//+------------------------------------------------------------------+
