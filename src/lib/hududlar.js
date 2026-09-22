/* ============================================================
   HUDUDLAR — Oʻzbekiston viloyatlari, tumanlari va shaharlari.
   Bemorni roʻyxatga olishda manzil tanlash uchun.

   Bemor chet el fuqarosi boʻlsa, shu joyda viloyat oʻrniga
   MDH (SNG) davlatlari roʻyxati koʻrsatiladi — Sozlamalar.jsx
   yoki bemor_qabul() ga tegilmaydi, faqat shu forma ichida
   ishlatiladi.

   ROʻYXATGA NIMA KIRADI
     · barcha tumanlar;
     · viloyatga (respublikaga) boʻysunuvchi shaharlar —
       "... shahri" deb yoziladi.
     Nomi bir xil boʻlganda ikkalasi ham chiqadi, chunki bu
     ikki xil joy: masalan "Fargʻona tumani" va "Fargʻona shahri",
     "Buxoro tumani" va "Buxoro shahri".

     Tumanga boʻysunuvchi kichik shaharlar (Poytugʻ, Gʻazalkent
     kabi) roʻyxatda yoʻq — ular oʻz tumani ostida
     turadi, aniq joyi esa "Mahalla" va "Koʻcha" maydonlarida
     yoziladi.

     Istisnolar: Andijondagi Qorasuv shahri (mijoz soʻrovi bilan),
     Namangan shahri ichidagi Davlatobod va
     Yangi Namangan tumanlari roʻyxatda bor: bemorlar oʻzini
     aynan shunday ataydi. Rasmiy hisobda ular viloyat emas,
     Namangan shahri tarkibida.

   JAMI: 177 ta tuman, 32 ta shahar, 14 ta hudud.
   Manba: en.wikipedia.org (Districts of Uzbekistan va viloyat
   sahifalari), gov.uz viloyat portallari, viloyat statistika
   boshqarmalari. 2026-yil sentabr holatiga.
   ============================================================ */

export const VILOYATLAR = [
  {
    nomi: 'Qoraqalpogʻiston Respublikasi',
    tumanlar: [
      'Amudaryo', 'Beruniy', 'Boʻzatov', 'Chimboy', 'Ellikqalʼa', 'Kegeyli',
      'Moʻynoq', 'Nukus tumani', 'Nukus shahri', 'Qanlikoʻl', 'Qoʻngʻirot',
      'Qoraoʻzak', 'Shumanay', 'Taxiatosh', 'Taxtakoʻpir', 'Toʻrtkoʻl',
      'Xoʻjayli'
    ]
  },
  {
    nomi: 'Andijon viloyati',
    tumanlar: [
      'Andijon tumani', 'Andijon shahri', 'Asaka', 'Baliqchi', 'Boʻston',
      'Buloqboshi', 'Izboskan', 'Jalaquduq', 'Marhamat', 'Oltinkoʻl',
      'Paxtaobod', 'Qorasuv shahri', 'Qoʻrgʻontepa', 'Shahrixon', 'Ulugʻnor',
      'Xoʻjaobod', 'Xonobod shahri'
    ]
  },
  {
    nomi: 'Buxoro viloyati',
    tumanlar: [
      'Buxoro tumani', 'Buxoro shahri', 'Gʻijduvon', 'Jondor',
      'Kogon tumani', 'Kogon shahri', 'Olot', 'Peshku', 'Qorakoʻl',
      'Qorovulbozor', 'Romitan', 'Shofirkon', 'Vobkent'
    ]
  },
  {
    nomi: 'Fargʻona viloyati',
    tumanlar: [
      'Bagʻdod', 'Beshariq', 'Buvayda', 'Dangʻara', 'Fargʻona tumani',
      'Fargʻona shahri', 'Furqat', 'Margʻilon shahri', 'Oltiariq',
      'Oʻzbekiston', 'Qoʻqon shahri', 'Qoʻshtepa', 'Quva', 'Quvasoy shahri',
      'Rishton', 'Soʻx', 'Toshloq', 'Uchkoʻprik', 'Yozyovon'
    ]
  },
  {
    nomi: 'Jizzax viloyati',
    tumanlar: [
      'Arnasoy', 'Baxmal', 'Doʻstlik', 'Forish', 'Gʻallaorol',
      'Jizzax shahri', 'Mirzachoʻl', 'Paxtakor', 'Sharof Rashidov',
      'Yangiobod', 'Zafarobod', 'Zarbdor', 'Zomin'
    ]
  },
  {
    nomi: 'Namangan viloyati',
    tumanlar: [
      'Chortoq', 'Chust', 'Davlatobod', 'Kosonsoy', 'Mingbuloq',
      'Namangan tumani', 'Namangan shahri', 'Norin', 'Pop', 'Toʻraqoʻrgʻon',
      'Uchqoʻrgʻon', 'Uychi', 'Yangi Namangan', 'Yangiqoʻrgʻon'
    ]
  },
  {
    nomi: 'Navoiy viloyati',
    tumanlar: [
      'Gʻozgʻon shahri', 'Karmana', 'Konimex', 'Navbahor', 'Navoiy shahri',
      'Nurota', 'Qiziltepa', 'Tomdi', 'Uchquduq', 'Xatirchi',
      'Zarafshon shahri'
    ]
  },
  {
    nomi: 'Qashqadaryo viloyati',
    tumanlar: [
      'Chiroqchi', 'Dehqonobod', 'Gʻuzor', 'Kasbi', 'Kitob', 'Koʻkdala',
      'Koson', 'Mirishkor', 'Muborak', 'Nishon', 'Qamashi', 'Qarshi tumani',
      'Qarshi shahri', 'Shahrisabz tumani', 'Shahrisabz shahri', 'Yakkabogʻ'
    ]
  },
  {
    nomi: 'Samarqand viloyati',
    tumanlar: [
      'Bulungʻur', 'Ishtixon', 'Jomboy', 'Kattaqoʻrgʻon tumani',
      'Kattaqoʻrgʻon shahri', 'Narpay', 'Nurobod', 'Oqdaryo', 'Pastdargʻom',
      'Paxtachi', 'Payariq', 'Qoʻshrabot', 'Samarqand tumani',
      'Samarqand shahri', 'Toyloq', 'Urgut'
    ]
  },
  {
    nomi: 'Sirdaryo viloyati',
    tumanlar: [
      'Boyovut', 'Guliston tumani', 'Guliston shahri', 'Mirzaobod',
      'Oqoltin', 'Sardoba', 'Sayxunobod', 'Shirin shahri', 'Sirdaryo',
      'Xovos', 'Yangiyer shahri'
    ]
  },
  {
    nomi: 'Surxondaryo viloyati',
    tumanlar: [
      'Angor', 'Bandixon', 'Boysun', 'Denov', 'Jarqoʻrgʻon', 'Muzrabot',
      'Oltinsoy', 'Qiziriq', 'Qumqoʻrgʻon', 'Sariosiyo', 'Sherobod',
      'Shoʻrchi', 'Termiz tumani', 'Termiz shahri', 'Uzun'
    ]
  },
  {
    nomi: 'Toshkent viloyati',
    tumanlar: [
      'Angren shahri', 'Bekobod tumani', 'Bekobod shahri', 'Boʻka',
      'Boʻstonliq', 'Chinoz', 'Chirchiq shahri', 'Nurafshon shahri',
      'Ohangaron tumani', 'Ohangaron shahri', 'Olmaliq shahri',
      'Oqqoʻrgʻon', 'Oʻrtachirchiq', 'Parkent', 'Piskent', 'Qibray',
      'Quyichirchiq', 'Toshkent tumani', 'Yangiyoʻl tumani',
      'Yangiyoʻl shahri', 'Yuqorichirchiq', 'Zangiota'
    ]
  },
  {
    nomi: 'Xorazm viloyati',
    tumanlar: [
      'Bogʻot', 'Gurlan', 'Hazorasp', 'Qoʻshkoʻpir', 'Shovot',
      'Tuproqqalʼa', 'Urganch tumani', 'Urganch shahri', 'Xiva tumani',
      'Xiva shahri', 'Xonqa', 'Yangiariq', 'Yangibozor'
    ]
  },
  {
    nomi: 'Toshkent shahri',
    tumanlar: [
      'Bektemir', 'Chilonzor', 'Mirobod', 'Mirzo Ulugʻbek', 'Olmazor',
      'Sergeli', 'Shayxontohur', 'Uchtepa', 'Yakkasaroy', 'Yangihayot',
      'Yashnobod', 'Yunusobod'
    ]
  }
]

/* Chet el fuqarosi tanlaganda — "Viloyat" oʻrniga shu roʻyxat
   chiqadi. "Boshqa" tanlansa mamlakat nomi qoʻlda yoziladi. */
export const SNG_DAVLATLAR = [
  'Rossiya', 'Qozogʻiston', 'Qirgʻiziston', 'Tojikiston', 'Turkmaniston',
  'Belarus', 'Armaniston', 'Ozarbayjon', 'Moldova', 'Boshqa'
]
