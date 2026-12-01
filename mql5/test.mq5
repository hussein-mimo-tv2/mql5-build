//+------------------------------------------------------------------+
//| Test EA - Tiger compile check                                    |
//+------------------------------------------------------------------+
#property strict
#property description "Minimal EA to verify MetaEditor compiles MQL5 here"

input double Lots = 0.01;

int OnInit()
  {
   Print("Hello MT5 from Tiger");
   return(INIT_SUCCEEDED);
  }

void OnDeinit(const int reason)
  {
  }

void OnTick()
  {
   if(PositionsTotal() == 0)
      Print("No open positions, Lots=", Lots);
  }
//+------------------------------------------------------------------+
