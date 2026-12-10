#!/usr/bin/env python3
"""Idempotent: add Creamsource, Litepanels, Fiilex, Lupo and Zhiyun fixtures (2026-12-10).
Run from repo root. Numbers copied from the official pages/datasheets named in each source_url/source_note; nothing derived.
Fixtures without a printed lux figure get photometry [] / confidence 'missing' (hidden from the catalogue)."""
import json
D = "2026-12-10"
def P(lux, d, cct, beam=None, mod=None): return {"lux": lux, "distance_m": d, "modifier": mod, "cct": cct, "beam_deg": beam}
def F(id, brand, line, model, kind, watts, cct, rgb, ph, size, url, note, mount=None, hsi=None):
    f = dict(id=id, brand=brand, line=line, model=model, kind=kind, watts=watts, cct=cct, rgb=rgb, photometry=ph,
        size_mm=size, mount=mount, status="current", source_url=url, accessed=D,
        confidence="datasheet" if ph else "missing", source_note=note, hsi=hsi, gm_tint=None)
    if hsi: f["color_source"] = {"hsi": {"url": url, "accessed": D}}
    return f
NEW = {"creamsource": [], "litepanels": [], "fiilex": [], "lupo": [], "zhiyun": []}
# ---- Creamsource (official product pages) ----
def CS(slug, id, model, kind, w, cct, ph, size, note):
    NEW["creamsource"].append(F(id, "Creamsource", "Vortex" if "vortex" in id else "Creamsource", model, kind, w, cct, True if cct else None, ph, size,
        f"https://creamsource.com/product/{slug}/", "Official product page. " + note + (" DATASHEET." if ph else " MISSING photometry on purpose: the page prints no lux or lumen figure for this model. Hidden from the catalogue until one is found.")))
CS("C3","creamsource-c3","C3","fresnel",3000,[2200,15000],[P(10000,10,None,18,"Spot"),P(1500,10,None,60,"Flood")],None,
   "Spot 18 deg 10,000 lx at 10 m, flood 60 deg 1,500 lx at 10 m ('average'); no CCT is printed for the lux figures (null), stored at 10 m. 3000 W. CRI/TLCI 98 typical. Size not read.")
CS("vortex2","creamsource-vortex2","Vortex2","panel",160,None,[P(3410,3,5600,20,"Native 20 deg")],[390,207.6,183.6],"160 W. 20 deg beam 3410 lx at 3 m, 5600K, open face as printed. Size excl. yoke. CCT range not printed (null).")
CS("vortex2","creamsource-vortex2-soft","Vortex2 Soft","panel",160,None,[P(662,3,5600,110,"Open Face")],[390,207.6,183.6],"160 W. 110 deg beam 662 lx at 3 m, 5600K, open face. Size excl. yoke. CCT range not printed (null).")
CS("vortex4","creamsource-vortex4","Vortex4","panel",325,[2200,15000],[],[380,380,121],"325 W, native 20 deg, 2200-15000K, 380 x 380 x 121 mm excl. yoke.")
CS("vortex4","creamsource-vortex4-soft","Vortex4 Soft","panel",325,[2200,15000],[P(1180,3,5600,110,"Open Face")],[380,380,121],"325 W. 110 deg beam 29,100 lumens and 1,180 lux at 3 m, 5600K, open face. Size excl. yoke.")
CS("vortex8","creamsource-vortex8","Vortex8","panel",650,[2200,15000],[],[690,380,121],"650 W, native 20 deg, 2200-15000K, 690 x 380 x 121 mm excl. yoke.")
CS("vortex8","creamsource-vortex8-soft","Vortex8 Soft","panel",650,[2200,15000],[P(2340,3,5600,110,"Open Face")],[690,380,121],"650 W. 110 deg beam 58,200 lumens and 2,340 lux at 3 m, 5600K, open face. Size excl. yoke.")
CS("vortex24","creamsource-vortex24","Vortex24","panel",1950,None,[P(27560,3,5600,20,"Naked")],[964,686,258],"1950 W. 20 deg beam 90,000 lumens and 27,560 lux at 3 m, 5600K, naked. Size excl. yoke. CCT range not printed on this page (null).")
CS("vortex24","creamsource-vortex24-soft","Vortex24 Soft","panel",1950,None,[P(7822,3,3200,110,"Naked")],[964,686,258],"1950 W. 110 deg beam, over 190,000 lumens and 7,822 lux at 3 m, 3200K (the page gives 3200K here, not 5600K), naked. Size excl. yoke. CCT range not printed (null).")
CS("micro","creamsource-micro","Micro","cob",80,[2700,6500],[],[223,207,105],"80 W, 13 deg beam, 2700-6500K, 223 x 207 x 105 mm.")
CS("spacex","creamsource-spacex","SpaceX","panel",1200,[2200,15000],[],[590,590,187],"1200 W, 115 deg naked / 50 deg with optics, 2200-15000K, 590 mm dia x 187 mm excl. yoke (stored as 590 x 590 x 187).")
# ---- Litepanels ----
LP = "https://www.litepanels.com/en/products/"
def LPf(id, line, model, kind, w, cct, ph, size, url, note, hsi=None):
    NEW["litepanels"].append(F(id, "Litepanels", line, model, kind, w, cct, False if line=="Astra IP" or line=="Studio X" else True, ph, size, url, note + " DATASHEET.", hsi=hsi))
G = LP + "gemini/"
LPf("litepanels-gemini-1x1-soft","Gemini","Gemini 1x1 Soft","panel",None,[2700,10000],[P(614,3,5600,95,"Daylight"),P(557,3,3200,95,"Tungsten")],None,LP+"gemini-1x1/",
    "Official page: 'Lux at 10ft/3m: 614 (Daylight), 557 (Tungsten)', beam 95 deg, field 157 deg, CRI 97, TLCI 94, 5.3 kg. 'Daylight' stored as 5600K and 'Tungsten' as 3200K (the 2x1 Hard page states these). Watts not printed (null).",hsi=True)
LPf("litepanels-gemini-1x1-hard","Gemini","Gemini 1x1 Hard","panel",None,[2700,10000],[P(3023,3,5600,46,"Daylight"),P(2455,3,3200,46,"Tungsten")],None,LP+"gemini-1x1-hard/",
    "Lux at 10ft/3m: 3023 (Daylight), 2455 (Tungsten) from the Gemini series overview page (https://www.litepanels.com/en/products/gemini/); the product page says 'over 3000 lux'. Beam 46 deg, CRI/TLCI 98, 6 kg. Daylight/Tungsten stored as 5600K/3200K. Watts not printed (null).",hsi=True)
LPf("litepanels-gemini-2x1-soft","Gemini","Gemini 2x1 Soft","panel",None,[2700,10000],[P(1079,3,5600,93,"Daylight"),P(906,3,3200,93,"Tungsten")],None,LP+"gemini-2x1-soft/",
    "Lux at 10ft/3m: 1079 (Daylight), 906 (Tungsten), beam 93 deg, field 156 deg, CRI 99, TLCI 99, 10.1 kg. Daylight/Tungsten stored as 5600K/3200K. Watts not printed (null).",hsi=True)
LPf("litepanels-gemini-2x1-hard","Gemini","Gemini 2x1 Hard","panel",500,[2700,10000],[P(23000,3,5600,20,"No diffuser"),P(2800,3,5600,100,"Domed diffuser"),P(20000,3,3200,20,"No diffuser"),P(2300,3,3200,100,"Domed diffuser")],[634,320,176],LP+"gemini-2x1-hard/",
    "Spec table, lux at 10ft/3m: Daylight 5600K 23.000 no diffuser / 2.800 domed; Tungsten 3200K 20.000 / 2.300 (dot as thousands separator). Beam 20 deg, domed diffuser printed as >100 deg (stored 100). 500 W nominal. Size 634 x 320 x 176 mm (page lists width 634, height 320, depth 176).",hsi=True)
AI = "https://www.litepanels.com/wp-content/uploads/2024/04/LP-AstraIP-Onesheet-2024.pdf"
for sid, nm, w, dl, tu, sz, wt in (("half","Astra IP Half",63,1500,1400,[432,308,106],"3.1"),("1x1","Astra IP 1x1",125,3000,2800,[431,427,108],"4.4"),("2x1","Astra IP 2x1",250,5500,5200,[687,426,123],"7.8")):
    LPf(f"litepanels-astra-ip-{sid}","Astra IP",nm,"panel",w,[2700,6500],[P(dl,3,5600,30,"No diffuser"),P(tu,3,3200,30,"No diffuser")],sz,AI,
        f"Official one-sheet (PDF read with PDFKit): lux at 10ft/3m no diffuser {dl} at 5600K, {tu} at 3200K, beam 30 deg, nominal power {w} W, {wt} kg incl. yoke. Size is the one-sheet 'dimensions with yoke' (W x H x D, 43.2x30.8x10.6 cm style).")
SX = LP + "studio-x-led-fresnels/"
sx = [("x2",60,828,142,731,126),("x3",100,1886,237,1602,205),("x4",150,3107,518,2599,443),("x5",200,4213,708,3533,608),("x6",300,8064,626,6228,515),("x7",360,10122,756,8201,617)]
for n, w, ds, df, ts, tf in sx:
    LPf(f"litepanels-studio-{n}","Studio X",f"Studio {n.upper()} Bi-Color",  "fresnel",w,[2700,6500],[P(ds,5,5600,None,"Spot"),P(df,5,5600,None,"Flood"),P(ts,5,3200,None,"Spot"),P(tf,5,3200,None,"Flood")],None,SX,
        f"Official overview table (lux at 5 m): daylight spot {ds}, flood {df}; tungsten spot {ts}, flood {tf}. {w} W power consumption, CRI/TLCI 97. Daylight/tungsten stored as 5600K/3200K as the page labels them; spot/flood angles not printed (null). CCT range 2700-6500K from the page text.")
LPf("litepanels-lykos-plus","Lykos","Lykos+","panel",None,[3200,5600],[P(2000,1,5600,None,"Lower bound")],None,LP+"lykosplus/",
    "Page: 'over 2,000 lux at 3ft/1m at 5600K' - a lower bound, stored as 2000 (not a measurement). CCT 3200-5600K, CRI/TLCI 96, 0.5 kg. Watts not printed (null).")
# ---- Fiilex (official datasheet PDFs; lux = the larger of each FC/Lux pair, FC x 10.76 checked) ----
FX = "https://www.fiilex.com/downloads/"
def FXf(id, model, w, size, url, ds, spot, flood, tab, sz):
    ph = []
    for cct, rows in (("3200", tab[0]), ("5600", tab[1])):
        for d, a, b in rows:
            ph += [P(a, d, int(cct), spot[0], spot[1]), P(b, d, int(cct), flood[0], flood[1])]
    NEW["fiilex"].append(F(id, "Fiilex", "Fiilex", model, "fresnel", w, [2000,10000], True, ph, size, url,
        f"Official datasheet PDF ({url.rsplit('/',1)[1]}), photometric table read with PDFKit and cross-checked (FC x 10.76 = lux). Spot/flood rows at the printed distances, 3200K and 5600K. {w} W max AC. CRI/TLCI 95/90 typical. Size L x W x H as printed. DATASHEET."))
FXf("fiilex-q10-color","Q10 COLOR",900,[502,459,636],FX+"Q10/5100066-009_DATASHEET for Q10 COLOR.pdf",None,(11,"Spot with fresnel"),(65,"Flood with fresnel"),
    ([(3,20712,2869),(5,7099,1281),(10,1729,384)],[(3,23716,3285),(5,8129,1467),(10,1979,440)]),None)
FXf("fiilex-q8-color","Q8 COLOR LR",320,[347,323,499],FX+"Q8_CL/5100066-008_A4_DATASHEET for Q8 COLOR-LR.pdf",None,(12,"Spot"),(62,"Flood"),
    ([(1,80701,7497),(3,8553,861),(5,3078,331)],[(1,84341,7835),(3,8939,900),(5,3217,346)]),None)
FXf("fiilex-q6-color","Q6 COLOR",175,[197,283,397],FX+"Q6_CL/DATASHEET for Q6 COLOR.pdf",None,(11,"Spot"),(47,"Flood"),
    ([(2,19013,2931),(3,8551,1346),(5,3103,500)],[(2,19965,3016),(3,8904,1385),(5,3231,514)]),None)
FXf("fiilex-q5-color","Q5 COLOR",175,[197,283,397],FX+"Q5/5100066-001_A7_DATASHEET for Q5 COLOR.pdf",None,(12,"Spot"),(55,"Flood"),
    ([(1,45140,5549),(3,4062,499),(5,1806,222)],[(1,49918,6128),(3,4493,552),(5,1997,245)]),None)
FXf("fiilex-q3-color","Q3 COLOR LR",90,[144,174,230],FX+"Q3_CL/DATASHEET for Q3 COLOR-LR.pdf",None,(15,"Spot"),(45,"Flood"),
    ([(2,8371,1619),(3,3621,705),(7,670,145)],[(2,8312,1599),(3,3770,739),(7,697,149)]),None)
FXf("fiilex-p3-color","P3 COLOR",90,[122,152,206],FX+"P3/5100066-005_A5_DATASHEET for P3 COLOR.pdf",None,(20,"Spot with 20 deg fresnel"),(58,"Bare"),
    ([(1,9179,2697),(3,1005,354),(5,363,153)],[(1,9484,2787),(3,1039,366),(5,375,158)]),None)
# ---- Lupo (official Lupo Datasheet.pdf from lupo.it/en/download/lights-datasheet; lux at 1-5 m, 6500/5600/3200K columns) ----
LD = "https://www.lupo.it/download-file?id=1YCE_6_zawGPz8uHAJMBLiQbTUgOOLWvm"
names = {"Hyper":"HyperpanelPRO","Ultra":"UltrapanelPRO","Super":"SuperpanelPRO","Action":"ActionpanelPRO"}
slugs = {"Hyper":"hyperpanelpro","Ultra":"ultrapanelpro","Super":"superpanelpro","Action":"actionpanelpro"}
LUPO = [{"fam": "Hyper", "size": "30", "color": "dual", "typ": "soft", "cod": "500", "w": 280, "cct": [2800, 6500], "beam": 120, "dim": [350.0, 353.0, 117.0], "lux": {"1": [12000, 11800, 11000], "2": [3070, 3000, 2800], "3": [1450, 1400, 1280], "4": [860, 840, 780], "5": [560, 550, 520]}}, {"fam": "Hyper", "size": "30", "color": "dual", "typ": "hard", "cod": "501", "w": 280, "cct": [2800, 6500], "beam": 40, "dim": [350.0, 353.0, 117.0], "lux": {"1": [100000, 98000, 95000], "2": [26500, 25500, 24000], "3": [11500, 11000, 10500], "4": [6550, 6300, 5800], "5": [4150, 4100, 4000]}}, {"fam": "Ultra", "size": "30", "color": "dual", "typ": "hard", "cod": "800", "w": 220, "cct": [2800, 6500], "beam": 40, "dim": [350.0, 353.0, 117.0], "lux": {"1": [73000, 72000, 65000], "2": [19600, 19400, 17500], "3": [8600, 8600, 7900], "4": [4950, 4900, 4550], "5": [3200, 3200, 3000]}}, {"fam": "Ultra", "size": "30", "color": "dual", "typ": "soft", "cod": "810", "w": 220, "cct": [2800, 6500], "beam": 120, "dim": [350.0, 353.0, 117.0], "lux": {"1": [8600, 8350, 7800], "2": [2100, 2050, 2000], "3": [1100, 1000, 940], "4": [630, 620, 590], "5": [410, 400, 380]}}, {"fam": "Ultra", "size": "30", "color": "full", "typ": "hard", "cod": "817", "w": 220, "cct": [2800, 10000], "beam": 40, "dim": [350.0, 353.0, 117.0], "lux": {"1": [65000, 61000, 60000], "2": [16700, 16100, 15800], "3": [7100, 7000, 6900], "4": [4000, 3900, 3850], "5": [2600, 2550, 2500]}}, {"fam": "Ultra", "size": "30", "color": "full", "typ": "soft", "cod": "815", "w": 220, "cct": [2800, 10000], "beam": 120, "dim": [350.0, 353.0, 117.0], "lux": {"1": [6600, 6300, 6250], "2": [1600, 1550, 1430], "3": [750, 740, 700], "4": [450, 450, 420], "5": [300, 290, 280]}}, {"fam": "Super", "size": "30", "color": "dual", "typ": "hard", "cod": "400", "w": 220, "cct": [2800, 6500], "beam": 40, "dim": [350.0, 353.0, 117.0], "lux": {"1": [36500, 36000, 31000], "2": [9920, 9850, 8800], "3": [4360, 4300, 4050], "4": [2520, 2450, 2300], "5": [1690, 1650, 1550]}}, {"fam": "Super", "size": "30", "color": "dual", "typ": "soft", "cod": "410", "w": 220, "cct": [2800, 6500], "beam": 120, "dim": [350.0, 353.0, 177.0], "lux": {"1": [4250, 4200, 4150], "2": [1220, 1180, 1080], "3": [590, 560, 530], "4": [370, 340, 300], "5": [245, 230, 195]}}, {"fam": "Super", "size": "30", "color": "full", "typ": "hard", "cod": "418", "w": 220, "cct": [2800, 10000], "beam": 40, "dim": [350.0, 353.0, 117.0], "lux": {"1": [30000, 29000, 27500], "2": [7500, 7400, 7250], "3": [3300, 3250, 3100], "4": [1850, 1800, 1700], "5": [1250, 1200, 1150]}}, {"fam": "Super", "size": "30", "color": "full", "typ": "soft", "cod": "415", "w": 220, "cct": [2800, 10000], "beam": 120, "dim": [350.0, 353.0, 117.0], "lux": {"1": [3800, 3650, 3250], "2": [900, 880, 820], "3": [430, 420, 400], "4": [250, 250, 235], "5": [170, 160, 155]}}, {"fam": "Hyper", "size": "60", "color": "dual", "typ": "soft", "cod": "502", "w": 560, "cct": [2800, 6500], "beam": 120, "dim": [691.0, 465.0, 121.0], "lux": {"1": [24000, 23600, 22000], "2": [6140, 6000, 5600], "3": [2900, 2800, 2560], "4": [1720, 1680, 1560], "5": [1120, 1100, 1040]}}, {"fam": "Hyper", "size": "60", "color": "dual", "typ": "hard", "cod": "503", "w": 560, "cct": [2800, 6500], "beam": 40, "dim": [691.0, 465.0, 121.0], "lux": {"1": [200000, 196000, 190000], "2": [53000, 51000, 48000], "3": [23000, 22000, 21000], "4": [13100, 12600, 11600], "5": [8300, 8200, 8000]}}, {"fam": "Ultra", "size": "60", "color": "dual", "typ": "hard", "cod": "804", "w": 440, "cct": [2800, 6500], "beam": 40, "dim": [691.0, 465.0, 121.0], "lux": {"1": [146000, 143000, 130000], "2": [39600, 39000, 35000], "3": [17500, 17200, 15800], "4": [10000, 9800, 9400], "5": [6800, 6400, 6000]}}, {"fam": "Ultra", "size": "60", "color": "dual", "typ": "soft", "cod": "814", "w": 440, "cct": [2800, 6500], "beam": 120, "dim": [691.0, 465.0, 121.0], "lux": {"1": [17300, 16600, 15100], "2": [4400, 4280, 4050], "3": [2150, 2080, 1950], "4": [1320, 1290, 1180], "5": [850, 840, 800]}}, {"fam": "Ultra", "size": "60", "color": "full", "typ": "hard", "cod": "818", "w": 440, "cct": [2800, 10000], "beam": 40, "dim": [691.0, 465.0, 121.0], "lux": {"1": [130000, 122000, 120000], "2": [33400, 32200, 31600], "3": [14200, 14000, 13800], "4": [8000, 7800, 7700], "5": [5200, 5100, 5000]}}, {"fam": "Ultra", "size": "60", "color": "full", "typ": "soft", "cod": "816", "w": 440, "cct": [2800, 10000], "beam": 120, "dim": [691.0, 465.0, 121.0], "lux": {"1": [13200, 12600, 12500], "2": [3200, 3100, 2860], "3": [1500, 1480, 1400], "4": [900, 900, 840], "5": [600, 580, 560]}}, {"fam": "Super", "size": "60", "color": "dual", "typ": "hard", "cod": "404", "w": 440, "cct": [2800, 6500], "beam": 40, "dim": [691.0, 465.0, 121.0], "lux": {"1": [75000, 73000, 65000], "2": [23000, 21000, 19000], "3": [10000, 9500, 8250], "4": [5250, 5150, 4980], "5": [3900, 3700, 3100]}}, {"fam": "Super", "size": "60", "color": "dual", "typ": "soft", "cod": "414", "w": 440, "cct": [2800, 6500], "beam": 120, "dim": [691.0, 465.0, 121.0], "lux": {"1": [8500, 8400, 8300], "2": [2440, 2360, 2160], "3": [1180, 1120, 1060], "4": [740, 680, 600], "5": [490, 460, 390]}}, {"fam": "Super", "size": "60", "color": "full", "typ": "hard", "cod": "419", "w": 440, "cct": [2800, 10000], "beam": 40, "dim": [691.0, 465.0, 121.0], "lux": {"1": [60000, 58000, 55000], "2": [15000, 14800, 14500], "3": [6600, 6500, 6200], "4": [3700, 3600, 3500], "5": [2500, 2400, 2300]}}, {"fam": "Super", "size": "60", "color": "full", "typ": "soft", "cod": "416", "w": 440, "cct": [2800, 10000], "beam": 120, "dim": [691.0, 465.0, 121.0], "lux": {"1": [7600, 7300, 6500], "2": [1800, 1760, 1640], "3": [860, 840, 800], "4": [500, 500, 470], "5": [340, 320, 310]}}, {"fam": "Action", "size": None, "color": "dual", "typ": "hard", "cod": "600", "w": 60, "cct": [2800, 6500], "beam": 40, "dim": [261.0, 261.0, 125.0], "lux": {"1": [19000, 19000, 18000], "2": [4350, 4250, 4000], "3": [1880, 1850, 1700], "4": [1050, 1050, 950], "5": [670, 660, 610]}}, {"fam": "Action", "size": None, "color": "dual", "typ": "soft", "cod": "603", "w": 60, "cct": [2800, 6500], "beam": 120, "dim": [261.0, 261.0, 125.0], "lux": {"1": [1400, 1360, 1300], "2": [330, 330, 300], "3": [155, 155, 140], "4": [92, 90, 85], "5": [61, 60, 57]}}, {"fam": "Action", "size": None, "color": "full", "typ": "hard", "cod": "602", "w": 60, "cct": [2800, 10000], "beam": 40, "dim": [261.0, 261.0, 125.0], "lux": {"1": [19000, 19000, 18000], "2": [4350, 4250, 4000], "3": [1880, 1850, 1700], "4": [1050, 1050, 950], "5": [670, 660, 610]}}, {"fam": "Action", "size": None, "color": "full", "typ": "soft", "cod": "604", "w": 60, "cct": [2800, 10000], "beam": 120, "dim": [261.0, 261.0, 125.0], "lux": {"1": [1400, 1360, 1300], "2": [330, 330, 300], "3": [155, 155, 140], "4": [92, 90, 85], "5": [61, 60, 57]}}]
for r in LUPO:
    fam, sz, col, typ = r["fam"], r["size"], r["color"], r["typ"]
    tail = f"{col}-color-{typ}"
    id = f"lupo-{slugs[fam]}-" + (f"{sz}-" if sz else "") + tail
    model = f"{names[fam]}" + (f" {sz}" if sz else "") + f" {col.capitalize()} Color {typ.capitalize()}"
    ph = []
    for d in range(1, 6):
        v = r["lux"][str(d)]
        ph += [P(v[2], d, 3200, r["beam"], typ.capitalize()), P(v[1], d, 5600, r["beam"], typ.capitalize())]
    size = r["dim"]
    note = (f"Official Lupo datasheet (Cod {r['cod']}). Lux at 1-5 m for 3200K and 5600K (6500K column not stored); column order 6500/5600/3200 read from the table header. {r['w']} W, light beam {r['beam']} deg, CCT {r['cct'][0]}-{r['cct'][1]}K. Size mm as printed.")
    if id == "lupo-superpanelpro-30-dual-color-soft":
        size = None; note += " Depth printed as 177 on this page but 117 on its sibling pages, so size is left null."
    NEW["lupo"].append(F(id, "Lupo", names[fam], model, "panel", r["w"], r["cct"], True if col == "full" else None, ph, size,
        "https://www.lupo.it/en/video/" + id[5:], note + f" Datasheet: {LD} (read with PDFKit). DATASHEET."))
# ---- Zhiyun (official product pages) ----
ZY = "https://www.zhiyun-tech.com/en/product/detail/"
def ZYf(id, model, w, cct, rgb, lux, d, c, mod, size, pid, note, kind="cob"):
    NEW["zhiyun"].append(F(id, "Zhiyun", "MOLUS" if "molus" in id else "FIVERAY", model, kind, w, cct, rgb, [P(lux, d, c, None, mod)], size, ZY+pid,
        "Official product page. " + note + " Peak illuminance only, no beam angle printed (null). DATASHEET."))
ZYf("zhiyun-molus-x100","MOLUS X100",None,[2700,6500],False,3413,1,5500,"No modifier",[144.5,94,36.1],"1077","Max illuminance 3413 lux at 1 m, 5500K, 100%, without modifiers. 385 g. Watts not printed (null).")
ZYf("zhiyun-molus-x100-rgb","MOLUS X100 RGB",None,[2500,10000],True,3110,1,5500,"No modifier",[144.5,94,36.1],"1077","Max illuminance 3110 lux at 1 m, 5500K, 100%, without modifiers. 384 g. Watts not printed (null).")
ZYf("zhiyun-molus-x200","MOLUS X200",200,[2700,6500],False,19000,1,5500,"Lens reflector",[165,115,82],"1099","19000 lux at 1 m, 5500K, 100% with the lens reflector ('200W high-power output' in the intro). 800 g. Size printed as 165*115*82 mm.")
ZYf("zhiyun-molus-x200-rgb","MOLUS X200 RGB",200,[2500,10000],True,13400,1,5500,"Lens reflector",[165,115,82],"1099","13400 lux at 1 m, 5500K, 100% with the lens reflector. 830 g. Size printed as 165*115*82 mm.")
ZYf("zhiyun-fiveray-m40-se","FIVERAY M40 SE",None,[2700,8500],None,17100,0.5,5500,"Bare COB",None,"1121","17100 lux tested at 0.5 m, 5500K, 100%, bare COB; stored at 0.5 m. 250 g. Watts and size not read.")
ZYf("zhiyun-fiveray-m60-ultra","FIVERAY M60 Ultra",60,None,None,6490,1,6500,"Bare COB",None,"1132","6490 lux at 1 m, 6500K, 100%, bare COB. 60 W, 430 g. CCT range and size not read (null).")
for b, items in NEW.items():
    p = f"data/fixtures/{b}.json"
    try: d = json.load(open(p))
    except FileNotFoundError: d = []
    have = {f["id"] for f in d}
    d += [x for x in items if x["id"] not in have]
    json.dump(d, open(p, "w"), indent=1, ensure_ascii=False); open(p, "a").write("\n")
