import Foundation

/// A built-in dataset so the app has something useful to show on first launch.
enum SampleData {
    static let fileName = "World Cities.csv"

    static let csv = """
    City,Country,Region,Population,Area (km²),Density (/km²),Avg Rent (USD),Transit Score,Happiness Index,Founded
    Tokyo,Japan,Asia,37194000,2194,16952,1480,96,6.1,1457
    Delhi,India,Asia,32941000,1484,22197,720,54,3.8,1911
    Shanghai,China,Asia,29120000,6341,4592,1260,86,5.2,1291
    Dhaka,Bangladesh,Asia,23210000,306,75850,410,31,3.5,1608
    São Paulo,Brazil,South America,22620000,1521,14872,890,62,5.7,1554
    Cairo,Egypt,Africa,22180000,3085,7190,350,43,4.0,969
    Mexico City,Mexico,North America,22085000,1485,14872,980,68,5.9,1325
    Beijing,China,Asia,21893000,16411,1334,1150,89,5.3,1046
    Mumbai,India,Asia,20961000,603,34761,850,58,4.1,1508
    Osaka,Japan,Asia,19030000,225,84578,1180,92,5.9,1583
    "Washington, D.C.",United States,North America,6323000,177,35723,2450,74,6.7,1790
    New York City,United States,North America,20140000,1223,16467,3200,100,6.5,1624
    Karachi,Pakistan,Asia,16459000,3780,4354,380,27,3.4,1729
    Buenos Aires,Argentina,South America,15257000,2030,7516,760,71,5.6,1536
    Istanbul,Turkey,Europe,15460000,5343,2894,710,66,4.9,660
    Kolkata,India,Asia,15134000,1026,14750,420,49,4.0,1690
    Manila,Philippines,Asia,14406000,619,23273,590,40,4.5,1571
    Lagos,Nigeria,Africa,15388000,1171,13141,480,26,3.7,1861
    Rio de Janeiro,Brazil,South America,13544000,1200,11287,820,57,5.2,1565
    Kinshasa,DR Congo,Africa,14970000,9965,1502,510,19,3.3,1881
    Guangzhou,China,Asia,13635000,7434,1834,940,84,5.1,1918
    Los Angeles,United States,North America,12447000,1302,9560,2950,67,6.3,1781
    Moscow,Russia,Europe,12506000,2561,4883,1020,83,5.0,1147
    Shenzhen,China,Asia,12528000,1997,6274,1380,88,5.4,1979
    Lahore,Pakistan,Asia,13095000,1772,7390,340,35,3.6,1021
    Bangalore,India,Asia,13193000,741,17804,780,63,5.1,1537
    Paris,France,Europe,11173000,2845,3927,2240,94,6.8,250
    Bogotá,Colombia,South America,11287000,1775,6358,610,55,5.4,1538
    Jakarta,Indonesia,Asia,10916000,662,16489,520,47,4.3,1527
    Lima,Peru,South America,11153000,2672,4174,560,52,4.8,1535
    Bangkok,Thailand,Asia,10722000,1569,6834,740,60,4.7,1782
    Seoul,South Korea,Asia,9963000,605,16468,1420,95,5.8,18
    Chicago,United States,North America,9481000,6062,1563,2300,72,6.2,1833
    London,United Kingdom,Europe,9541000,1572,6070,2850,97,6.5,43
    Madrid,Spain,Europe,6777000,604,11220,1680,85,6.4,860
    Toronto,Canada,North America,6313000,630,10021,2100,78,6.7,1793
    Singapore,Singapore,Asia,6048000,734,8239,3050,98,6.6,1819
    Zurich,Switzerland,Europe,1446000,88,16432,3800,91,7.1,1291
    Sydney,Australia,Oceania,5396000,12368,436,2600,73,6.6,1788
    Vienna,Austria,Europe,1982000,414,4787,1850,93,7.3,1147
    Copenhagen,Denmark,Europe,1448000,525,2758,2400,90,7.6,1167
    Amsterdam,Netherlands,Europe,1171000,219,5347,2750,89,7.0,1275
    Barcelona,Spain,Europe,5640000,1015,5557,1760,88,6.5,15
    """
}
