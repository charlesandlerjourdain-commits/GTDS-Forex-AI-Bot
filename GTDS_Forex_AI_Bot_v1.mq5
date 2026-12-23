//+------------------------------------------------------------------+
//| GTDS Forex AI Bot - Version 1.0 (Demo-first)                     |
//| MT5 Expert Advisor. Attach to one chart/symbol, recommended M15.  |
//| Signals: EMA trend + RSI + MACD + Engulfing/Pin Bar.              |
//| SL: ATR-based. TP: risk/reward multiple.                          |
//+------------------------------------------------------------------+
#property copyright "GTDS"
#property version   "1.00"
#property strict

#include <Trade/Trade.mqh>
CTrade trade;

//--- General settings
input ulong  InpMagicNumber       = 23122026;
input ENUM_TIMEFRAMES InpTimeframe = PERIOD_M15;
input bool   InpEnableTrading     = true;
input int    InpMaxTradesPerDay   = 3;
input int    InpMaxSpreadPoints   = 30;

//--- Strategy settings
input int    InpFastEMA           = 50;
input int    InpSlowEMA           = 200;
input int    InpRSIPeriod         = 14;
input int    InpMACDFast          = 12;
input int    InpMACDSlow          = 26;
input int    InpMACDSignal        = 9;
input int    InpATRPeriod         = 14;
input double InpATRMultiplier     = 1.5;
input double InpRewardRisk        = 2.0;

//--- Risk settings
input double InpRiskPercent       = 1.0;   // Demo testing default; percentage of balance
input double InpMaxLot            = 1.0;   // Hard cap; broker min/step still apply

int hFastEMA = INVALID_HANDLE;
int hSlowEMA = INVALID_HANDLE;
int hRSI     = INVALID_HANDLE;
int hMACD    = INVALID_HANDLE;
int hATR     = INVALID_HANDLE;
datetime lastBarTime = 0;

//+------------------------------------------------------------------+
int OnInit()
{
   hFastEMA = iMA(_Symbol, InpTimeframe, InpFastEMA, 0, MODE_EMA, PRICE_CLOSE);
   hSlowEMA = iMA(_Symbol, InpTimeframe, InpSlowEMA, 0, MODE_EMA, PRICE_CLOSE);
   hRSI     = iRSI(_Symbol, InpTimeframe, InpRSIPeriod, PRICE_CLOSE);
   hMACD    = iMACD(_Symbol, InpTimeframe, InpMACDFast, InpMACDSlow,
                    InpMACDSignal, PRICE_CLOSE);
   hATR     = iATR(_Symbol, InpTimeframe, InpATRPeriod);

   if(hFastEMA == INVALID_HANDLE || hSlowEMA == INVALID_HANDLE ||
      hRSI == INVALID_HANDLE || hMACD == INVALID_HANDLE || hATR == INVALID_HANDLE)
   {
      Print("GTDS: Failed to create indicator handles. Error=", GetLastError());
      return INIT_FAILED;
   }

   trade.SetExpertMagicNumber(InpMagicNumber);
   trade.SetDeviationInPoints(20);
   Print("GTDS Forex AI Bot v1.0 initialized. DEMO testing only.");
   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   if(hFastEMA != INVALID_HANDLE) IndicatorRelease(hFastEMA);
   if(hSlowEMA != INVALID_HANDLE) IndicatorRelease(hSlowEMA);
   if(hRSI     != INVALID_HANDLE) IndicatorRelease(hRSI);
   if(hMACD    != INVALID_HANDLE) IndicatorRelease(hMACD);
   if(hATR     != INVALID_HANDLE) IndicatorRelease(hATR);
}

//+------------------------------------------------------------------+
void OnTick()
{
   if(!InpEnableTrading) return;
   if(!IsNewBar()) return;

   if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED) ||
      !MQLInfoInteger(MQL_TRADE_ALLOWED))
      return;

   if(HasOpenPosition()) return;
   if(CountEntriesToday() >= InpMaxTradesPerDay) return;

   long spread = 0;
   if(!SymbolInfoInteger(_Symbol, SYMBOL_SPREAD, spread)) return;
   if(spread > InpMaxSpreadPoints) return;

   double fast[], slow[], rsi[], macdMain[], macdSignal[], atr[];
   ArrayResize(fast, 3);
   ArrayResize(slow, 3);
   ArrayResize(rsi, 3);
   ArrayResize(macdMain, 3);
   ArrayResize(macdSignal, 3);
   ArrayResize(atr, 3);
   ArraySetAsSeries(fast, true);
   ArraySetAsSeries(slow, true);
   ArraySetAsSeries(rsi, true);
   ArraySetAsSeries(macdMain, true);
   ArraySetAsSeries(macdSignal, true);
   ArraySetAsSeries(atr, true);

   if(CopyBuffer(hFastEMA, 0, 0, 3, fast) < 3) return;
   if(CopyBuffer(hSlowEMA, 0, 0, 3, slow) < 3) return;
   if(CopyBuffer(hRSI, 0, 0, 3, rsi) < 3) return;
   if(CopyBuffer(hMACD, 0, 0, 3, macdMain) < 3) return;
   if(CopyBuffer(hMACD, 1, 0, 3, macdSignal) < 3) return;
   if(CopyBuffer(hATR, 0, 0, 3, atr) < 3) return;

   // Use the last fully closed candle (index 1).
   bool upTrend   = fast[1] > slow[1];
   bool downTrend = fast[1] < slow[1];

   bool bullishConfirm = (rsi[1] > 50.0 && rsi[1] < 70.0 &&
                          macdMain[1] > macdSignal[1]);
   bool bearishConfirm = (rsi[1] < 50.0 && rsi[1] > 30.0 &&
                          macdMain[1] < macdSignal[1]);

   bool bullishPattern = IsBullishEngulfing(1) || IsBullishPinBar(1);
   bool bearishPattern = IsBearishEngulfing(1) || IsBearishPinBar(1);

   if(atr[1] <= 0) return;

   if(upTrend && bullishConfirm && bullishPattern)
      OpenTrade(ORDER_TYPE_BUY, atr[1]);
   else if(downTrend && bearishConfirm && bearishPattern)
      OpenTrade(ORDER_TYPE_SELL, atr[1]);
}

//+------------------------------------------------------------------+
bool IsNewBar()
{
   datetime t[1];
   if(CopyTime(_Symbol, InpTimeframe, 0, 1, t) != 1) return false;
   if(t[0] == lastBarTime) return false;
   lastBarTime = t[0];
   return true;
}

//+------------------------------------------------------------------+
bool HasOpenPosition()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) == _Symbol &&
         (ulong)PositionGetInteger(POSITION_MAGIC) == InpMagicNumber)
         return true;
   }
   return false;
}

//+------------------------------------------------------------------+
int CountEntriesToday()
{
   datetime now = TimeCurrent();
   MqlDateTime dt;
   TimeToStruct(now, dt);
   dt.hour = 0; dt.min = 0; dt.sec = 0;
   datetime dayStart = StructToTime(dt);

   if(!HistorySelect(dayStart, now)) return 0;

   int count = 0;
   int total = HistoryDealsTotal();
   for(int i = 0; i < total; i++)
   {
      ulong deal = HistoryDealGetTicket(i);
      if(deal == 0) continue;

      if(HistoryDealGetString(deal, DEAL_SYMBOL) != _Symbol) continue;
      if((ulong)HistoryDealGetInteger(deal, DEAL_MAGIC) != InpMagicNumber) continue;
      if((ENUM_DEAL_ENTRY)HistoryDealGetInteger(deal, DEAL_ENTRY) == DEAL_ENTRY_IN)
         count++;
   }
   return count;
}

//+------------------------------------------------------------------+
bool IsBullishEngulfing(int shift)
{
   double o1 = iOpen(_Symbol, InpTimeframe, shift);
   double c1 = iClose(_Symbol, InpTimeframe, shift);
   double o2 = iOpen(_Symbol, InpTimeframe, shift + 1);
   double c2 = iClose(_Symbol, InpTimeframe, shift + 1);
   return (c2 < o2 && c1 > o1 && o1 <= c2 && c1 >= o2);
}

//+------------------------------------------------------------------+
bool IsBearishEngulfing(int shift)
{
   double o1 = iOpen(_Symbol, InpTimeframe, shift);
   double c1 = iClose(_Symbol, InpTimeframe, shift);
   double o2 = iOpen(_Symbol, InpTimeframe, shift + 1);
   double c2 = iClose(_Symbol, InpTimeframe, shift + 1);
   return (c2 > o2 && c1 < o1 && o1 >= c2 && c1 <= o2);
}

//+------------------------------------------------------------------+
bool IsBullishPinBar(int shift)
{
   double o = iOpen(_Symbol, InpTimeframe, shift);
   double c = iClose(_Symbol, InpTimeframe, shift);
   double h = iHigh(_Symbol, InpTimeframe, shift);
   double l = iLow(_Symbol, InpTimeframe, shift);
   double body = MathAbs(c - o);
   double range = h - l;
   if(range <= 0) return false;
   if(body < _Point) body = _Point;
   double lowerWick = MathMin(o, c) - l;
   double upperWick = h - MathMax(o, c);
   return (lowerWick >= body * 2.0 && upperWick <= body * 1.0 &&
           c > l + range * 0.55);
}

//+------------------------------------------------------------------+
bool IsBearishPinBar(int shift)
{
   double o = iOpen(_Symbol, InpTimeframe, shift);
   double c = iClose(_Symbol, InpTimeframe, shift);
   double h = iHigh(_Symbol, InpTimeframe, shift);
   double l = iLow(_Symbol, InpTimeframe, shift);
   double body = MathAbs(c - o);
   double range = h - l;
   if(range <= 0) return false;
   if(body < _Point) body = _Point;
   double upperWick = h - MathMax(o, c);
   double lowerWick = MathMin(o, c) - l;
   return (upperWick >= body * 2.0 && lowerWick <= body * 1.0 &&
           c < l + range * 0.45);
}

//+------------------------------------------------------------------+
double NormalizeVolume(double lots)
{
   double minLot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double maxLot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double step   = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);

   if(step <= 0) return 0.0;
   lots = MathMin(lots, MathMin(maxLot, InpMaxLot));
   lots = MathFloor(lots / step) * step;
   lots = NormalizeDouble(lots, 2);
   if(lots < minLot) return 0.0;
   return lots;
}

//+------------------------------------------------------------------+
double CalculateLots(double stopDistance)
{
   double balance = AccountInfoDouble(ACCOUNT_BALANCE);
   double riskMoney = balance * InpRiskPercent / 100.0;
   double tickSize = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   double tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);

   if(stopDistance <= 0 || tickSize <= 0 || tickValue <= 0 || riskMoney <= 0)
      return 0.0;

   double lossPerLot = (stopDistance / tickSize) * tickValue;
   if(lossPerLot <= 0) return 0.0;

   return NormalizeVolume(riskMoney / lossPerLot);
}

//+------------------------------------------------------------------+
void OpenTrade(ENUM_ORDER_TYPE orderType, double atrValue)
{
   MqlTick tick;
   if(!SymbolInfoTick(_Symbol, tick)) return;

   double stopDistance = atrValue * InpATRMultiplier;
   long stopsLevel = 0;
   SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL, stopsLevel);
   stopDistance = MathMax(stopDistance, (stopsLevel + 2) * _Point);

   double lots = CalculateLots(stopDistance);
   if(lots <= 0)
   {
      Print("GTDS: Lot size below broker minimum or risk calculation unavailable.");
      return;
   }

   double entry, sl, tp;
   int digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);

   if(orderType == ORDER_TYPE_BUY)
   {
      entry = tick.ask;
      sl = NormalizeDouble(entry - stopDistance, digits);
      tp = NormalizeDouble(entry + stopDistance * InpRewardRisk, digits);
      if(!trade.Buy(lots, _Symbol, 0.0, sl, tp, "GTDS BUY"))
         Print("GTDS BUY failed: ", trade.ResultRetcodeDescription());
   }
   else
   {
      entry = tick.bid;
      sl = NormalizeDouble(entry + stopDistance, digits);
      tp = NormalizeDouble(entry - stopDistance * InpRewardRisk, digits);
      if(!trade.Sell(lots, _Symbol, 0.0, sl, tp, "GTDS SELL"))
         Print("GTDS SELL failed: ", trade.ResultRetcodeDescription());
   }
}
//+------------------------------------------------------------------+
