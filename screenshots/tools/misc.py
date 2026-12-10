from lib import *
from PIL import Image
O='/Volumes/MrinmoySSD/ArtimsInfotech/Projects/Avdok/screenshots/'
def prev(name, out):
    Image.open(O+name).resize((1653,1072)).save(out)

# ---------- invoices ----------
e = Ed(O+'originals/06-invoices.png')
names = [((474,490,660,516),'Adding From Case','Rajesh Kumar'),
         ((1124,490,1288,516),'Yoo Testing 200','Kapoor Realty Pvt Ltd'),
         ((1773,490,1960,516),'Adding From Case','Sunita Devi'),
         ((474,811,660,837),'Adding From Case','Priya Nair'),
         ((1124,811,1400,837),'Testing Firm 23 (Assadasd)','Supreme Agro Industries'),
         ((1773,811,1915,837),'Jhsadvhajvda','Sharma & Sons Traders'),
         ((474,1132,750,1158),'Testing Firm 23 (Assadasd)','Supreme Agro Industries'),
         ((1124,1132,1400,1158),'Testing Firm 23 (Assadasd)','Mehta Constructions'),
         ((1773,1132,2050,1158),'Testing Firm 23 (Assadasd)','Eastern Logistics Ltd')]
for b,ref,new in names:
    e.text(b,new,ref,'Regular')
e.text((1093,1197,1272,1229),'₹118,500.00','₹59,952,116.00','SemiBold')
e.text((1630,1197,1659,1229),'4','21','SemiBold',align='r')
e.text((1743,875,1845,907),'₹36,000.00','₹360.00','SemiBold')
e.text((1743,1197,1845,1229),'₹40,000.00','₹400.00','SemiBold')
e.save(O+'_tmp_invoices.png'); prev('_tmp_invoices.png','prev_inv.png')

# ---------- reports ----------
e = Ed(O+'originals/08-reports.png')
e.text((1174,385,1314,414),'Sharma & Sons Traders','Jhsadvhajvda','Regular')
e.text((1204,503,1268,532),'₹36,000','₹360','SemiBold')
e.text((1604,503,1650,532),'₹5,000','₹50','SemiBold')
e.text((2003,503,2063,532),'₹31,000','₹310','SemiBold')
e.text((2218,716,2274,743),'- ₹5,000','- ₹50','SemiBold',align='r')
e.text((1204,776,1282,799),'Part payment','Hgcgfhc','Regular')
e.text((2218,878,2274,907),'₹36,000','₹360','SemiBold',align='r')
e.text((2147,908,2274,931),'Received: ₹5,000','Received: ₹50','Regular',align='r')
e.text((2147,933,2274,956),'Pending: ₹31,000','Pending: ₹310','Regular',align='r')
e.save(O+'_tmp_reports.png'); prev('_tmp_reports.png','prev_rep.png')

# ---------- file manager ----------
e = Ed(O+'originals/10-file-manager.png')
for y,ref,new in ((351,'2 items','148 items'),(455,'6 items','96 items'),(559,'7 items','12 items'),
                  (662,'1 item','38 items'),(766,'1 item','74 items'),(870,'0 items','212 items')):
    e.text((528,y-2,592,y+20),new,ref,'Regular')
e.text((528,628,576,656),'Contracts','Test','Medium')
e.text((528,731,608,760),'Court Orders','Testing','Medium')
e.text((528,836,560,864),'Invoices','tst','Medium')
e.save(O+'_tmp_files.png'); prev('_tmp_files.png','prev_files.png')

# ---------- approvals ----------
e = Ed(O+'originals/11-approvals.png')
for y in (487,671,855,1038,1221,1404):
    e.text((254,y-1,336,y+23),'Riya Sen','Test 30','Regular')
e.text((1436,378,1527,407),'Riya Sen','Test 30','Medium')
e.text((1074,646,1266,682),'Office Stationery & Printing','Testing yoo 2','SemiBold')
e.text((225,1174,768,1203),'New Case Registration Request: CS-1482/26','New Case Registration Request: R24534543R3','SemiBold')
e.text((225,1357,770,1386),'New Case Type Registration Request: Probate','New Case Type Registration Request: Testing 3','SemiBold')
e.save(O+'_tmp_approvals.png'); prev('_tmp_approvals.png','prev_app.png')
