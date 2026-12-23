/// The recorded course (demo_fixtures.dart) in English: each Chinese text of the recording and what `?lang=en` shows.
/// `test/demo/demo_backend_test.dart` fails when one is missing.
library;

final _cjk = RegExp('[\u3000-\u9fff\uff00-\uffef]');

/// Whether [s] still has Chinese in it.
bool hasChinese(String s) => _cjk.hasMatch(s);

/// [s] in English: a whole text of the recording, or the names and file names inside it.
String demoEnglish(String s) {
  if (!hasChinese(s)) return s;
  final whole = _texts[s] ?? _names[s];
  if (whole != null) return whole;
  var out = s.replaceAll('購買歷程', 'purchase-journey');
  for (final e in _names.entries) {
    out = out.replaceAll(e.key, e.value.replaceAll(' ', '-'));
  }
  return out;
}

const _names = {
  '陳雅婷': 'Ya-Ting Chen',
  '張家豪': 'Chia-Hao Chang',
  '李佳穎': 'Chia-Ying Li',
  '黃柏翰': 'Po-Han Huang',
  '吳欣怡': 'Hsin-Yi Wu',
  '劉冠廷': 'Kuan-Ting Liu',
  '蔡宜蓁': 'Yi-Chen Tsai',
  '楊承恩': 'Cheng-En Yang',
  '許詠晴': 'Yung-Ching Hsu',
  '鄭宇軒': 'Yu-Hsuan Cheng',
  '謝沛晴': 'Pei-Ching Hsieh',
  '郭子睿': 'Tzu-Jui Kuo',
  '洪若瑜': 'Jo-Yu Hung',
  '曾品翔': 'Pin-Hsiang Tseng',
  '邱于庭': 'Yu-Ting Chiu',
  '廖俊宏': 'Chun-Hung Liao',
  '賴姿穎': 'Tzu-Ying Lai',
  '徐浩然': 'Hao-Jan Hsu',
  '周芷萱': 'Chih-Hsuan Chou',
  '葉哲維': 'Che-Wei Yeh',
  '蘇亭妤': 'Ting-Yu Su',
  '莊凱文': 'Kai-Wen Chuang',
  '呂佳蓉': 'Chia-Jung Lu',
  '江冠宇': 'Kuan-Yu Chiang',
  '何思妤': 'Ssu-Yu Ho',
  '高梓豪': 'Tzu-Hao Kao',
  '羅心妍': 'Hsin-Yen Lo',
  '潘柏宇': 'Po-Yu Pan',
  '簡郁婷': 'Yu-Ting Chien',
  '游承翰': 'Cheng-Han Yu',
  '林語彤': 'Yu-Tung Lin',
  '彭芸萱': 'Yun-Hsuan Peng',
};

const _texts = {
  '示範大學': 'Demo University',
  '行銷管理': 'Marketing management',
  '商學大樓 B201': 'Business Bldg B201',
  '大一必修。每週二上課，課堂使用 UniCou 點名、即時作答與小考。':
      'First-year core course, every Tuesday. We use UniCou in class for attendance, live questions and quizzes.',
  '第 2 週課後練習：消費者購買歷程': 'Week 2 exercise: the consumer purchase journey',
  '期中報告：品牌 STP 分析': 'Midterm report: brand STP analysis',
  '期中報告分組與上台順序': 'Midterm report: groups and presentation order',
  '歡迎修課！課程進行方式說明': 'Welcome! How this course works',
  '「STP」中的 T 指的是什麼？': 'What does the T in STP stand for?',
  '一件商品成本 {{c}} 元，若要有 40% 的毛利率，售價應訂多少元？': 'A product costs {{c}} dollars. What price gives a gross margin of 40%?',
  '這週的課程內容，哪一部分你覺得最不清楚？': 'Which part of this week\'s class is the least clear to you?',
  '你最常在哪個平台看到品牌廣告？': 'Where do you see brand ads most often?',
  '目標市場選擇（Targeting）': 'Targeting',
  '市場測試（Testing）': 'Testing',
  '交易（Trading）': 'Trading',
  '趨勢（Trend）': 'Trend',
  '剛剛的 4P 例子可以再舉一個服務業的嗎？': 'Could you give another 4Ps example, from a service business?',
  'STP 裡的「目標市場」和「市場區隔」差在哪裡？': 'How is a target market different from a market segment?',
  '價格策略會考計算題嗎？': 'Will pricing come up as a calculation in the exam?',
  '投影片會上傳嗎？': 'Will the slides be uploaded?',
  '期中報告可以用自己打工的店家當案例嗎？': 'Can I use the shop where I work part-time for the midterm report?',
  '第 1 章 行銷概論': 'Chapter 1: Introduction to marketing',
  '第 2 章 消費者行為': 'Chapter 2: Consumer behaviour',
  '第 3 章 市場區隔與定位': 'Chapter 3: Segmentation and positioning',
  '期中報告互評': 'Midterm report peer review',
  '第一次小考：行銷基本概念': 'Quiz 1: marketing basics',
  '下列哪一項是「市場區隔」常用的人口統計變數？': 'Which of these is a demographic variable often used in market segmentation?',
  '用一句話說明：你心目中「定位（Positioning）」最成功的一個品牌是哪個？為什麼？': 'In one sentence: which brand has the best positioning, and why?',
  '以下哪些屬於「推廣（Promotion）」的手法？（可複選）': 'Which of these are ways of promotion? (choose all)',
  '「4P」行銷組合中，「通路」指的是哪一個 P？': 'In the 4Ps, which P stands for the channel?',
  '用自己最近一次網購經驗，畫出購買決策的五個階段。': 'Draw the five stages of the purchase decision for something you bought online recently.',
  '選一個你熟悉的品牌，分析它的市場區隔、目標市場與定位。\n\n- 以 PDF 繳交，A4 3–5 頁\n- 檔名：學號_姓名.pdf\n- 引用資料請註明出處':
      'Pick a brand you know and analyse its segmentation, target market and positioning.\n\n'
      '- Hand in a PDF, 3–5 A4 pages\n- File name: studentno_name.pdf\n- Give the source of anything you quote',
  '期中報告依名單上的組別進行，第一週第 1–3 組上台，第二週第 4–6 組上台。報告當天會開放同儕互評，請帶手機。': 'Groups present in list order: groups 1–3 in the first week, groups 4–6 in the second. We will peer review in class, so bring your phone.',
  '各位同學好：\n\n本學期每週二第 3–4 節在商學大樓 B201 上課。課堂會用 UniCou 點名、即時作答與小考，請大家先下載 App 或用瀏覽器開啟 unicou.app，並用學校帳號登入。\n\n點名需要輸入投影上的 6 位數點名碼，每 10 秒更換一次，請到教室再簽到。':
      'Hello everyone,\n\nWe meet every Tuesday, periods 3–4, in Business Bldg B201. We use UniCou for attendance, live questions and quizzes: '
      'get the app or open unicou.app in a browser, and sign in with your school account.\n\n'
      'To check in, type the 6-digit code on the screen. It changes every 10 seconds, so check in once you are in the room.',
  '分享你看到的好廣告': 'Share a good ad you saw',
  '這週看到哪支廣告讓你印象深刻？貼上連結並說說它的目標市場是誰。': 'Which ad stood out for you this week? Post a link and say who it is aimed at.',
  '期中報告問題集中區': 'Questions about the midterm report',
  '關於期中報告的問題請在這裡回覆，其他同學也看得到答案。': 'Ask about the midterm report here, so everyone can see the answers.',
  '依年齡、性別、所得把市場分群，屬於哪一種區隔變數？': 'Grouping a market by age, gender and income uses which kind of variable?',
  '人口統計變數': 'Demographic',
  '心理變數': 'Psychographic',
  '行為變數': 'Behavioural',
  '地理變數': 'Geographic',
  '以下哪些屬於「推廣」的手法？': 'Which of these are ways of promotion?',
  '廣告': 'Advertising',
  '公關活動': 'Public relations',
  '促銷': 'Sales promotion',
  '擴充產品線': 'Extending the product line',
  'STP 中的「P」代表什麼？（請寫英文單字）': 'What does the P in STP stand for? (one word)',
  '請以一個你熟悉的品牌為例，說明它的目標市場與定位（100 字內）。': 'Describe the target market and positioning of a brand you know (100 words or fewer).',
  '五個階段都有寫到，例子很具體。': 'All five stages are there, with concrete examples.',
  '資訊蒐集的部分可以再多寫一點。': 'Write a little more about the information search.',
  '很完整！': 'Very thorough!',
  '方案評估的比較很清楚。': 'The comparison of alternatives is clear.',
  '購後行為可以再補充。': 'Add more on behaviour after the purchase.',
  '以全聯為例，目標市場是重視價格的家庭主婦與小家庭，定位是「實在真便宜」的平價超市。':
      'PX Mart targets price-conscious households and small families, and positions itself as the honest low-price supermarket.',
  'Dyson 鎖定願意為科技與設計付高價的消費者，定位成高端家電品牌。':
      'Dyson targets people willing to pay more for technology and design, and positions itself as a premium appliance brand.',
  'IKEA 的目標市場是年輕上班族與小家庭，定位為平價又有設計感的家具。':
      'IKEA targets young workers and small families, and positions itself as affordable furniture with good design.',
  '星巴克鎖定都會上班族，定位是家與公司之外的「第三空間」。': 'Starbucks targets city workers and positions itself as the “third place” between home and work.',
  'Uniqlo 目標是重視實穿與價格的大眾，定位為平價、高品質的基本款服飾。':
      'Uniqlo targets everyone who cares about practicality and price, and positions itself as affordable, high-quality basics.',
};
