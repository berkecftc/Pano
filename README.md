<div align="center">

<img src="docs/logo.png" width="160" alt="Pano logosu">

# Pano

**Kopyaladığın hiçbir şeyi kaybetme.**<br>
macOS için pano yöneticisi. Geçmişin ekranın altında açılır, seçtiğin öğe doğrudan çalıştığın uygulamaya yapışır.

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white)
![Swift](https://img.shields.io/badge/Swift-SwiftUI%20%2B%20AppKit-F05138?logo=swift&logoColor=white)
![Bağımlılık yok](https://img.shields.io/badge/ba%C4%9F%C4%B1ml%C4%B1l%C4%B1k-yok-2EA44F)
[![Lisans: MIT](https://img.shields.io/badge/lisans-MIT-3B82F6)](LICENSE)

<img src="docs/browse.gif" width="820" alt="Pano geçmişinde kartlar arasında geziniliyor, bir görsel önizleniyor, hızlı yapıştırma numaraları beliriyor ve panolar arasında geçiliyor">

</div>

## Neden Pano?

macOS yalnızca son kopyaladığın şeyi hatırlar. Pano hepsini saklar ve klavyeden elini çekmeden geri getirir: paneli aç, birkaç harf yaz, Return'e bas.

## Özellikler

### 📋 Görsel geçmiş

- Metin, bağlantı, görsel, dosya ve renkler kendi önizlemesiyle kart olarak durur
- Her kart, kopyalandığı uygulamanın simgesini ve rengini taşır
- Aynı şeyi yeniden kopyalarsan kopyası oluşmaz, kart başa geçer

### 🔍 Anında arama

Yazmaya başlaman yeter. Türkçe karakter farkını gözetmez, görsellerin içindeki yazıyı da bulur; tür, uygulama ve tarihe göre süzer.

<div align="center">
<img src="docs/search.gif" width="820" alt="Fatura yazınca içinde bu kelime geçen görsel bulunuyor, ardından bağlantı filtresi uygulanıyor">
</div>

### 📌 Panolar

Sık kullandığın şablonları, bağlantıları ve renkleri adlandırdığın panolara sabitle. Geçmişin süresi dolsa da sabitlediklerin kalır.

### 🗂️ Yapıştırma yığını

Arka arkaya birkaç şey kopyala, sonra her <kbd>⌘</kbd><kbd>V</kbd> sıradakini yapıştırsın. Form doldururken ve belgeler arasında içerik taşırken işe yarar.

<div align="center">
<img src="docs/stack.gif" width="360" alt="Kopyalanan dört öğe yığında sıralanıyor, yapıştırdıkça sıradaki öne geçiyor">
</div>

### 👁️ Önizleme ve düzenleme

Boşluk tuşuyla metni, görseli, dosyayı ya da web sayfasını aç. Metni biçimlendir, görseli döndür, rengi HEX, RGB ve HSL olarak kopyala.

## Kısayollar

| İşlem | Kısayol |
| --- | --- |
| **Paneli aç veya kapat** | <kbd>⌃</kbd><kbd>⌘</kbd><kbd>V</kbd> |
| **Yapıştırma yığını** | <kbd>⌃</kbd><kbd>⌘</kbd><kbd>C</kbd> |
| **Yapıştır** | <kbd>↩</kbd>, düz metin için <kbd>⇧</kbd><kbd>↩</kbd> |
| **İlk dokuz öğeyi yapıştır** | <kbd>⌘</kbd><kbd>1</kbd> – <kbd>⌘</kbd><kbd>9</kbd> |
| **Ara** | Yazmaya başla ya da <kbd>⌘</kbd><kbd>F</kbd> |
| **Önizle / düzenle / yeniden adlandır** | <kbd>Boşluk</kbd> / <kbd>⌘</kbd><kbd>E</kbd> / <kbd>⌘</kbd><kbd>R</kbd> |
| **Yeni metin / yeni pano** | <kbd>⌘</kbd><kbd>N</kbd> / <kbd>⇧</kbd><kbd>⌘</kbd><kbd>N</kbd> |
| **Panolar arasında geç** | <kbd>⌘</kbd><kbd>←</kbd> <kbd>⌘</kbd><kbd>→</kbd> |
| **Sil / geri al** | <kbd>⌫</kbd> / <kbd>⌘</kbd><kbd>Z</kbd> |
| **Kaydı duraklat** | <kbd>⌘</kbd><kbd>T</kbd> |

İlk iki kısayol Ayarlar'dan değiştirilebilir.

## Kurulum

**Gerekenler:** macOS 14 veya üzeri ve Xcode.

```bash
git clone https://github.com/berkecftc/Pano.git
cd Pano
./build.sh
mv build/Pano.app /Applications/
open /Applications/Pano.app
```

Doğrudan yapıştırma için paneldeki **Doğrudan yapıştırmayı aç** düğmesine bas ve açılan sayfada **+** ile Pano'yu ekle. Sayfanın adı macOS 27'de *System & App Protection Override*, önceki sürümlerde *Erişilebilirlik*. İzin vermezsen Pano öğeyi kopyalar, yapıştırmayı sen yaparsın.

> [!NOTE]
> `build.sh` varsayılan olarak yerel imza kullanır. Bu yüzden her yeni derlemeden sonra izni yenilemen gerekir. Kendi sertifikanla imzalarsan izin kalıcı olur: `PANO_SIGN_ID="Apple Development: …" ./build.sh`

## Nasıl çalışır?

| Konu | Yaklaşım |
| --- | --- |
| **Kopya algılama** | macOS pano değişikliğini bildirmediği için yalnızca değişiklik sayacı yoklanır; içerik sadece sayaç değişince okunur. |
| **Depolama** | Yerel SQLite veritabanı. Silinen içeriğin üzerine yazılır. |
| **Görselde metin** | Apple Vision ile cihaz üzerinde tanınır. |
| **Yapıştırma** | Panel odağı çalmaz, içerik önceki uygulamaya gider. Klavye düzeninden bağımsızdır. |
| **Gizlilik** | Parola yöneticilerinin gizli işaretlediği içerik ve seçtiğin uygulamalar kaydedilmez. Hesap veya analitik yoktur. |

Geçmiş bu Mac'te durur ve şifrelenmez. Bağlantı başlıklarını indirme seçeneği kapalı gelir.

<details>
<summary><b>Kod yapısı</b></summary>

| Dosya | Görevi |
| --- | --- |
| `PanoCore/Classifier.swift` | Kopyalanan içeriğin türünü tanır |
| `PanoCore/Store.swift` | SQLite deposu, arama, panolar |
| `PanoCore/PasteboardIO.swift` | Sistem panosunu okur ve yazar |
| `Pano/ClipboardMonitor.swift` | Yeni kopyaları yakalar |
| `Pano/AppModel.swift` | Durum, seçim ve eylemler |
| `Pano/BarController.swift`, `BarView.swift`, `CardView.swift` | Alt panel ve klavye |
| `Pano/Preview.swift`, `Stack.swift`, `Settings.swift` | Önizleme, yığın, ayarlar |
| `Pano/Paster.swift`, `Keyboard.swift`, `PermissionGuide.swift` | Yapıştırma, kısayollar, izin |
| `scripts/` | Uygulama simgesini çizer, bu sayfadaki görüntüleri kaydeder |

</details>

<details>
<summary><b>Testler</b></summary>

```bash
swift test                               # veri katmanı
swift run Pano --demo --selftest         # arayüz ve klavye akışı
```

`--demo`, örnek verilerle ve ayrı bir panoyla çalışır; gerçek geçmişine dokunmaz.

</details>

## Lisans

[MIT](LICENSE)

<sub>Pano bağımsız bir projedir. Apple, macOS ve diğer ürün adları sahiplerinin ticari markalarıdır.</sub>
