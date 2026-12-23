
//+------------------------------------------------------------------+
//| GTDS Forex AI Bot v2.0                                           |
//| Multi-symbol Expert Advisor for MetaTrader 5                    |
//| Demo testing required                                            |
//+------------------------------------------------------------------+
#property strict
#property version "2.00"

#include <Trade/Trade.mqh>
CTrade trade;

//--- Main settings
input string Symbols = "XAUUSD,GBPUSD,EURUSD";
input ENUM_TIMEFRAMES Timeframe = PERIOD_M15;
input ulong MagicNumber = 20261223;

input double RiskPercent = 1.0;
input double MaxDailyLossPercent = 3.0;
input int MaxTradesPerDay = 3;

input int FastEMA = 50;
input int SlowEMA = 200;
input int RSIPeriod = 14;
input int ATRPeriod = 14;

input double ATR_Stop_Multiplier = 2.0;
input double RewardRiskRatio = 2.0;
input double ATR_Trailing_Multiplier = 1.5;

input int MaxSpreadPoints = 50;
input int SlippagePoints = 20;

//--- Symbol structure
struct BotSymbol
{
   string name;
   int fastHandle;
   int slowHandle;
   int rsiHandle;
   int macdHandle;
   int atrHandle;
   datetime lastBar;
};

BotSymbol Market[];
int MarketCount = 0;

double DayStartEquity = 0;
int CurrentDay = 0;
int TradesToday = 0;
bool DailyStop = false;

//+------------------------------------------------------------------+
//| Daily storage                                                    |
//+------------------------------------------------------------------+
string DailyKey(string suffix)
{
   return "GTDS_" + IntegerToString((long)AccountInfoInteger(ACCOUNT_LOGIN))
          + "_" + IntegerToString((long)MagicNumber)
          + "_" + IntegerToString(CurrentDay) + "_" + suffix;
}

void InitializeDailyLimits()
{
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);

   int today = dt.year * 10000 + dt.mon * 100 + dt.day;

   if(today != CurrentDay)
   {
      CurrentDay = today;

      string equityKey = DailyKey("EQUITY");
      string tradesKey = DailyKey("TRADES");
      string stopKey = DailyKey("STOP");

      if(GlobalVariableCheck(equityKey))
         DayStartEquity = GlobalVariableGet(equityKey);
      else
      {
         DayStartEquity = AccountInfoDouble(ACCOUNT_EQUITY);
         GlobalVariableSet(equityKey, DayStartEquity);
      }

      if(GlobalVariableCheck(tradesKey))
         TradesToday = (int)GlobalVariableGet(tradesKey);
      else
      {
         TradesToday = 0;
         GlobalVariableSet(tradesKey, 0);
      }

      if(GlobalVariableCheck(stopKey))
         DailyStop = GlobalVariableGet(stopKey) > 0;
      else
      {
         DailyStop = false;
         GlobalVariableSet(stopKey, 0);
      }
   }
}

void CheckDailyLoss()
{
   if(DayStartEquity <= 0) return;

   double equity = AccountInfoDouble(ACCOUNT_EQUITY);
   double lossPercent =
      (DayStartEquity - equity) / DayStartEquity * 100.0;

   if(lossPercent >= MaxDailyLossPercent)
   {
      DailyStop = true;
      GlobalVariableSet(DailyKey("STOP"), 1);
   }
}

//+------------------------------------------------------------------+
//| Lot calculation                                                  |
//+------------------------------------------------------------------+
double CalculateLot(string symbol, ENUM_ORDER_TYPE orderType,
                    double entry, double stopLoss)
{
   double riskMoney =
      AccountInfoDouble(ACCOUNT_EQUITY) * RiskPercent / 100.0;

   double profit = 0;

   if(!OrderCalcProfit(orderType, symbol, 1.0,
                       entry, stopLoss, profit))
      return 0;

   double lossPerLot = MathAbs(profit);

   if(lossPerLot <= 0) return 0;

   double lot = riskMoney / lossPerLot;

   double minLot = SymbolInfoDouble(symbol, SYMBOL_VOLUME_MIN);
   double maxLot = SymbolInfoDouble(symbol, SYMBOL_VOLUME_MAX);
   double step = SymbolInfoDouble(symbol, SYMBOL_VOLUME_STEP);

   if(step <= 0) return 0;

   lot = MathFloor(lot / step) * step;
   lot = MathMin(lot, maxLot);

   if(lot < minLot) return 0;

   int digits = 2;
   if(step >= 1.0) digits = 0;
   else if(step >= 0.1) digits = 1;
   else if(step >= 0.01) digits = 2;
   else if(step >= 0.001) digits = 3;
   else digits = 4;

   return NormalizeDouble(lot, digits);
}

//+------------------------------------------------------------------+
//| Candle patterns                                                   |
//+------------------------------------------------------------------+
bool BullishEngulfing(MqlRates &c[], int i)
{
   return c[i].close > c[i].open &&
          c[i+1].close < c[i+1].open &&
          c[i].close > c[i+1].open &&
          c[i].open < c[i+1].close;
}

bool BearishEngulfing(MqlRates &c[], int i)
{
   return c[i].close < c[i].open &&
          c[i+1].close > c[i+1].open &&
          c[i].close < c[i+1].open &&
          c[i].open > c[i+1].close;
}

bool BullishPinBar(MqlRates &c[], int i)
{
   double body = MathAbs(c[i].close - c[i].open);
   double lower = MathMin(c[i].open,c[i].close)-c[i].low;
   double upper = c[i].high-MathMax(c[i].open,c[i].close);

   return lower > body * 2.0 && lower > upper * 1.5;
}

bool BearishPinBar(MqlRates &c[], int i)
{
   double body = MathAbs(c[i].close - c[i].open);
   double upper = c[i].high-MathMax(c[i].open,c[i].close);
   double lower = MathMin(c[i].open,c[i].close)-c[i].low;

   return upper > body * 2.0 && upper > lower * 1.5;
}

//+------------------------------------------------------------------+
//| Position check                                                   |
//+------------------------------------------------------------------+
bool HasOurPosition(string symbol)
{
   if(!PositionSelect(symbol)) return false;

   return (ulong)PositionGetInteger(POSITION_MAGIC) == MagicNumber;
}

//+------------------------------------------------------------------+
//| Open trade                                                       |
//+------------------------------------------------------------------+
void OpenTrade(string symbol, ENUM_ORDER_TYPE type, double atr)
{
   if(DailyStop || TradesToday >= MaxTradesPerDay) return;
   if(HasOurPosition(symbol)) return;

   MqlTick tick;
   if(!SymbolInfoTick(symbol, tick)) return;

   double point = SymbolInfoDouble(symbol, SYMBOL_POINT);
   int digits = (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS);

   if(point <= 0) return;

   double spread = (tick.ask - tick.bid) / point;
   if(spread > MaxSpreadPoints) return;

   double entry = (type == ORDER_TYPE_BUY) ? tick.ask : tick.bid;

   double stopDistance = atr * ATR_Stop_Multiplier;
   double minStop =
      SymbolInfoInteger(symbol, SYMBOL_TRADE_STOPS_LEVEL) * point;

   stopDistance = MathMax(stopDistance, minStop + point);

   double sl, tp;

   if(type == ORDER_TYPE_BUY)
   {
      sl = entry - stopDistance;
      tp = entry + stopDistance * RewardRiskRatio;
   }
   else
   {
      sl = entry + stopDistance;
      tp = entry - stopDistance * RewardRiskRatio;
   }

   sl = NormalizeDouble(sl, digits);
   tp = NormalizeDouble(tp, digits);

   double lot = CalculateLot(symbol, type, entry, sl);
   if(lot <= 0) return;

   bool result = false;

   if(type == ORDER_TYPE_BUY)
      result = trade.Buy(lot, symbol, 0, sl, tp, "GTDS v2 BUY");
   else
      result = trade.Sell(lot, symbol, 0, sl, tp, "GTDS v2 SELL");

   if(result &&
      (trade.ResultRetcode() == TRADE_RETCODE_DONE ||
       trade.ResultRetcode() == TRADE_RETCODE_DONE_PARTIAL))
   {
      TradesToday++;
      GlobalVariableSet(DailyKey("TRADES"), TradesToday);
   }
   else
   {
      Print("GTDS trade error: ", trade.ResultRetcode(),
            " ", trade.ResultRetcodeDescription());
   }
}

//+------------------------------------------------------------------+
//| Signal analysis                                                  |
//+------------------------------------------------------------------+
void AnalyzeSymbol(int index)
{
   string symbol = Market[index].name;

   MqlRates candles[];
   ArraySetAsSeries(candles, true);

   if(CopyRates(symbol, Timeframe, 0, 4, candles) < 4)
      return;

   if(candles[0].time == Market[index].lastBar)
      return;

   Market[index].lastBar = candles[0].time;

   double fast[], slow[], rsi[], macd[], signal[], atr[];

   ArraySetAsSeries(fast,true);
   ArraySetAsSeries(slow,true);
   ArraySetAsSeries(rsi,true);
   ArraySetAsSeries(macd,true);
   ArraySetAsSeries(signal,true);
   ArraySetAsSeries(atr,true);

   if(CopyBuffer(Market[index].fastHandle,0,0,3,fast)<3) return;
   if(CopyBuffer(Market[index].slowHandle,0,0,3,slow)<3) return;
   if(CopyBuffer(Market[index].rsiHandle,0,0,3,rsi)<3) return;
   if(CopyBuffer(Market[index].macdHandle,0,0,3,macd)<3) return;
   if(CopyBuffer(Market[index].macdHandle,1,0,3,signal)<3) return;
   if(CopyBuffer(Market[index].atrHandle,0,0,3,atr)<3) return;

   bool bullishCandle =
      BullishEngulfing(candles,1) || BullishPinBar(candles,1);

   bool bearishCandle =
      BearishEngulfing(candles,1) || BearishPinBar(candles,1);

   bool buySignal =
      fast[1] > slow[1] &&
      rsi[1] > 50 && rsi[1] < 70 &&
      macd[1] > signal[1] &&
      bullishCandle;

   bool sellSignal =
      fast[1] < slow[1] &&
      rsi[1] < 50 && rsi[1] > 30 &&
      macd[1] < signal[1] &&
      bearishCandle;

   if(atr[1] <= 0) return;

   if(buySignal)
      OpenTrade(symbol, ORDER_TYPE_BUY, atr[1]);

   if(sellSignal)
      OpenTrade(symbol, ORDER_TYPE_SELL, atr[1]);
}

//+------------------------------------------------------------------+
//| Trailing stop                                                    |
//+------------------------------------------------------------------+
void ManageTrailingStops()
{
   for(int i=PositionsTotal()-1; i>=0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;

      if((ulong)PositionGetInteger(POSITION_MAGIC) != MagicNumber)
         continue;

      string symbol = PositionGetString(POSITION_SYMBOL);

      int marketIndex = -1;

      for(int j=0; j<MarketCount; j++)
      {
         if(Market[j].name == symbol)
         {
            marketIndex = j;
            break;
         }
      }

      if(marketIndex < 0) continue;

      double atr[];
      ArraySetAsSeries(atr,true);

      if(CopyBuffer(Market[marketIndex].atrHandle,0,0,2,atr)<2)
         continue;

      if(atr[1] <= 0) continue;

      MqlTick tick;
      if(!SymbolInfoTick(symbol,tick)) continue;

      double point = SymbolInfoDouble(symbol,SYMBOL_POINT);
      int digits = (int)SymbolInfoInteger(symbol,SYMBOL_DIGITS);

      ENUM_POSITION_TYPE type =
         (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);

      double oldSL = PositionGetDouble(POSITION_SL);
      double tp = PositionGetDouble(POSITION_TP);
      double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);

      double distance = atr[1] * ATR_Trailing_Multiplier;
      double newSL = oldSL;

      if(type == POSITION_TYPE_BUY)
      {
         if(tick.bid - openPrice < atr[1]) continue;

         double candidate = NormalizeDouble(tick.bid-distance,digits);

         if(oldSL == 0 || candidate > oldSL + point)
            newSL = candidate;
      }
      else
      {
         if(openPrice - tick.ask < atr[1]) continue;

         double candidate = NormalizeDouble(tick.ask+distance,digits);

         if(oldSL == 0 || candidate < oldSL - point)
            newSL = candidate;
      }

      if(newSL != oldSL)
      {
         if(!trade.PositionModify(ticket,newSL,tp))
            Print("Trailing stop error: ",
                  trade.ResultRetcodeDescription());
      }
   }
}

//+------------------------------------------------------------------+
//| Initialization                                                   |
//+------------------------------------------------------------------+
int OnInit()
{
   trade.SetExpertMagicNumber(MagicNumber);
   trade.SetDeviationInPoints(SlippagePoints);

   string names[];
   int count = StringSplit(Symbols,',',names);

   if(count <= 0) return INIT_FAILED;

   ArrayResize(Market,count);

   for(int i=0; i<count; i++)
   {
      StringTrimLeft(names[i]);
      StringTrimRight(names[i]);

      Market[i].name = names[i];

      if(!SymbolSelect(names[i],true))
      {
         Print("Symbol not available: ",names[i]);
         return INIT_FAILED;
      }

      Market[i].fastHandle =
         iMA(names[i],Timeframe,FastEMA,0,MODE_EMA,PRICE_CLOSE);

      Market[i].slowHandle =
         iMA(names[i],Timeframe,SlowEMA,0,MODE_EMA,PRICE_CLOSE);

      Market[i].rsiHandle =
         iRSI(names[i],Timeframe,RSIPeriod,PRICE_CLOSE);

      Market[i].macdHandle =
         iMACD(names[i],Timeframe,12,26,9,PRICE_CLOSE);

      Market[i].atrHandle =
         iATR(names[i],Timeframe,ATRPeriod);

      Market[i].lastBar = 0;

      if(Market[i].fastHandle==INVALID_HANDLE ||
         Market[i].slowHandle==INVALID_HANDLE ||
         Market[i].rsiHandle==INVALID_HANDLE ||
         Market[i].macdHandle==INVALID_HANDLE ||
         Market[i].atrHandle==INVALID_HANDLE)
      {
         Print("Indicator initialization failed: ",names[i]);
         return INIT_FAILED;
      }
   }

   MarketCount = count;

   InitializeDailyLimits();
   EventSetTimer(10);

   Print("GTDS Forex AI Bot v2.0 initialized.");

   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
//| Main timer                                                       |
//+------------------------------------------------------------------+
void OnTimer()
{
   InitializeDailyLimits();
   CheckDailyLoss();
   ManageTrailingStops();

   if(DailyStop || TradesToday >= MaxTradesPerDay)
      return;

   for(int i=0; i<MarketCount; i++)
      AnalyzeSymbol(i);
}

//+------------------------------------------------------------------+
//| Cleanup                                                          |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   EventKillTimer();

   for(int i=0; i<MarketCount; i++)
   {
      IndicatorRelease(Market[i].fastHandle);
      IndicatorRelease(Market[i].slowHandle);
      IndicatorRelease(Market[i].rsiHandle);
      IndicatorRelease(Market[i].macdHandle);
      IndicatorRelease(Market[i].atrHandle);
   }

   Print("GTDS Forex AI Bot v2.0 stopped.");
}
//+------------------------------------------------------------------+
