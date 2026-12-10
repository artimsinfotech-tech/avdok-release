from lib import *
O='/Volumes/MrinmoySSD/ArtimsInfotech/Projects/Avdok/screenshots/'
e = Ed(O+'originals/03-cases.png')
# clone card 2 downward (before edits) -> reads as a scrolled list
e.copy_region((443,840,1332,1197), 0, 381, clip_bottom=1487)
# stats
e.text((439,260,470,296),'148','2','SemiBold',calib='h')
e.text((1086,260,1116,296),'112','2','SemiBold',calib='h')
e.text((1733,260,1765,296),'36','0','SemiBold',calib='h')
# card 1
e.text((474,522,579,541),'CS-1482/26','SDFASDASD','SemiBold',align='m',fit=True)
e.row([('t',(465,561,558,596),'Rajesh Kumar','Asdasd','Bold'),
       ('t',(560,568,587,591),'vs','vs','Regular'),
       ('t',(590,561,782,596),'Kapoor Realty Pvt Ltd','Yoo Testing 200','Bold'),
       ('c',(785,567,808,591))])
# card 2
def card2(dy, badge, n1, n2, complex_, ctype):
    e.text((473,869+dy,563,889+dy),badge,'MHVJHVH','SemiBold',align='m',fit=True)
    e.row([('t',(465,910+dy,583,944+dy),n1,'Assadasd','Bold'),
           ('c',(586,913+dy,609,937+dy)),
           ('t',(613,917+dy,641,938+dy),'vs','vs','Regular'),
           ('t',(644,910+dy,822,944+dy),n2,'Sdfsdfsdfsdffs','Bold')])
    e.text((637,988+dy,1092,1014+dy),complex_,'Senior Civil Judge Court, Avanigadda (SFSDFSFSD)','Regular')
    e.text((597,1024+dy,899,1050+dy),ctype,'A.T.C. - ANDHRA TENANCY CASE','Regular')
card2(381,'CR-402/26','Priya Nair','Eastern Logistics Ltd','District Court Complex, Jalpaiguri','Money Suit')
card2(0,'OS-215/26','Sunita Devi','Mehta Constructions','Senior Civil Judge Court, Siliguri (CC-2291)','Civil Suit')
# right pane
e.text((1472,545,1606,572),'CS-1482/26','SDFASDASD','SemiBold',align='m',fit=True)
e.row([('t',(1461,608,1574,650),'Rajesh Kumar','Asdasd','Bold'),
       ('t',(1578,615,1612,644),'vs','vs','Regular'),
       ('t',(1616,608,1851,650),'Kapoor Realty Pvt Ltd','Yoo Testing 200','Bold'),
       ('c',(1855,614,1887,644))])
e.text((1694,1247,1824,1276),'CS-1482/26','SDFASDASD','Regular')
e.save(O+'_tmp_cases.png')
from PIL import Image
Image.open(O+'_tmp_cases.png').resize((1653,1072)).save('prev.png')
