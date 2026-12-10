import sys
from lib import *
O='/Volumes/MrinmoySSD/ArtimsInfotech/Projects/Avdok/screenshots/'
def dash(src, dst):
    e = Ed(O+'originals/'+src)
    # stat numbers
    e.text((438,266,480,310),'148','2','Bold',calib='h')
    e.text((926,266,960,310),'112','2','Bold',calib='h')
    e.text((1413,266,1450,310),'36','0','Bold',calib='h')
    e.text((1900,266,1925,310),'2','1','Bold',calib='h')
    # hearing card 1
    e.text((1430,517,1534,541),'CS-1482/26','SDFASDASD','SemiBold',align='m',fit=True)
    e.row([('t',(1421,560,1511,594),'Rajesh Kumar','Asdasd','Bold'),
           ('t',(1516,566,1540,588),'vs','vs','Regular'),
           ('t',(1545,560,1735,594),'Kapoor Realty Pvt Ltd','Yoo Testing 200','Bold'),
           ('c',(1738,565,1762,589))])
    # hearing card 2
    e.text((1428,824,1517,847),'OS-215/26','MHVJHVH','SemiBold',align='m',fit=True)
    e.row([('t',(1421,869,1538,899),'Sunita Devi','Assadasd','Bold'),
           ('c',(1541,873,1566,895)),
           ('t',(1570,875,1596,894),'vs','vs','Regular'),
           ('t',(1600,869,1776,899),'Mehta Constructions','Sdfsdfsdfsdffs','Bold')])
    e.text((1593,948,2048,971),'Senior Civil Judge Court, Siliguri (CC-2291)','Senior Civil Judge Court, Avanigadda (SFSDFSFSD)','Regular')
    e.text((1553,985,1855,1007),'Civil Suit','A.T.C. - ANDHRA TENANCY CASE','Regular')
    # pending task card
    e.text((491,1180,583,1197),'OS-215/26','MHVJHVH','SemiBold',align='m',fit=True)
    e.row([('t',(484,1211,586,1242),'Sunita Devi','Assadasd','Bold'),
           ('c',(589,1215,610,1237)),
           ('t',(618,1218,643,1236),'vs','vs','Regular'),
           ('t',(648,1211,803,1242),'Mehta Constructions','Sdfsdfsdfsdffs','Bold')])
    e.text((532,1350,602,1374),'Riya Sen','Test 30','SemiBold')
    text_ul(e,(1459,1312,1594,1333),'98301 24567','3423423423','Regular')
    # appointment
    e.text((1426,1262,1553,1290),'Abhishek Sen','Abhishake','Bold')
    e.save(O+'_tmp_'+dst)
dash('01-dashboard-light.png','dash_light.png')
dash('02-dashboard-dark.png','dash_dark.png')
