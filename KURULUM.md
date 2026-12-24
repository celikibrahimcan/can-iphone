# CAN iPhone uygulaması: kurulum

Gerekenler: Windows bilgisayarda kurulu CAN, ücretsiz bir GitHub hesabı, USB kablo, bir Apple hesabı (asıl hesabın yerine bunun için açılmış ayrı bir hesap daha iyi).

## 1. iPhone dosyasını (IPA) üret

1. github.com'da yeni bir depo aç: **New repository**, ad `can-iphone`, **Public**.
2. Zip'i aç. Klasörün **içindekilerin hepsini** depo sayfasına sürükle (**uploading an existing file**), **Commit changes**'e bas.
3. **Actions** sekmesine geç. "iPhone uygulamasini derle" işi kendiliğinden başlar.
4. Yeşil tik çıkınca işe tıkla, en alttaki **CAN-iPhone** dosyasını indir ve zip'i aç. İçinden `CAN.ipa` çıkar.

Actions boşsa `.github` klasörü yüklenmemiştir. **Add file › Create new file** de, ada `.github/workflows/ipa.yml` yaz, zip'teki aynı dosyanın içini yapıştır.

Kırmızı çarpı çıkarsa işin içindeki hata yazısını kopyalayıp Claude'a gönder.

## 2. iPhone'a yükle

1. Bilgisayara Sideloadly'yi (sideloadly.io) ve istediği iTunes sürümünü kur.
2. iPhone'u kabloyla bağla, telefonda **Güven**'e bas.
3. `CAN.ipa`'yı Sideloadly'ye sürükle, Apple hesabını yaz, **Start**'a bas.
4. iPhone'da **Ayarlar › Genel › VPN ve Aygıt Yönetimi**'nden hesabına güven.
5. **Ayarlar › Gizlilik ve Güvenlik › Geliştirici Modu**'nu aç, telefon yeniden başlar.

Ücretsiz hesapta uygulama 7 günde bir yenilenmelidir. Uygulamayı silmeden aynı IPA'yı yeniden yükle; bağlantın durur.

## 3. CAN'a bağla

1. Telefon ve bilgisayar aynı kablosuz ağda olsun.
2. Bilgisayarda **CAN › Ayarlar › Cihazlar**'da CAN Hub'ı aç, **Telefon bağla**'ya bas. Windows sorarsa yalnız **Özel ağlar**'a izin ver.
3. iPhone'da CAN'ı aç, **Kodu okut**. Yerel ağ izni çıkarsa **İzin Ver**.

Ev dışından kullanmak için iki cihaza da Tailscale kur, aynı hesapla gir. Telefonla CAN arasındaki bağlantı evde şifresizdir (Android'de de böyle); ortak Wi-Fi'da yalnız Tailscale ile kullan.
