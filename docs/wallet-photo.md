# Фотокарта Wallet

В Swiss Knife откройте «Доступные модули» → «Фотокарта Wallet». Выберите фото, перетащите его или настройте положение и масштаб ползунками, затем нажмите «Сохранить». Приложение хранит кадрированные изображения и номер проекта в своём контейнере. Чтобы изменить кадрирование, выберите исходное фото снова. «Удалить оформление» удаляет локальное фото. Номер проекта, ранее экспортированные файлы и пропуск в Wallet сохраняются.

## Выпуск и добавление на iPhone

1. На iPhone с iOS 27 и кодом-паролем откройте «Фотокарта Wallet» → «Настроить эмитента». Для настройки нужен уже выданный Apple сертификат Pass Type ID с соответствующим ключом RSA в защищённом паролем файле `.p12` или `.pfx`. Выберите его из «На моём iPhone» и введите пароль в приложении. Выдача сертификата и подготовка файла относятся к первоначальной настройке эмитента. [Регистрация Pass Type ID и сертификата](https://developer.apple.com/help/account/capabilities/create-wallet-identifiers-and-certificates/) · [Импорт идентичности](https://developer.apple.com/documentation/security/importing-an-identity)
2. Укажите действительное назначение, название пропуска, имя эмитента, адрес, телефон и электронную почту. Swiss Knife проверит сертификат по цепочке Apple WWDR G4, определит Pass Type ID и Team ID и сохранит ключ и данные эмитента в Keychain приложения. Доступ к ним возможен на разблокированном устройстве с кодом-паролем. Элементы этого класса исключены из резервных копий и синхронизации iCloud Keychain. Пароль и исходный `.p12` приложение не сохраняет. Выбранный исходный файл остаётся там, где его разместил владелец. [Защита данных Keychain](https://support.apple.com/guide/security/keychain-data-protection-secb0694df1a/web) · [Цепочка WWDR](https://developer.apple.com/help/account/certificates/wwdr-intermediate-certificates/)
3. Сохраните кадрирование и нажмите «Добавить в Wallet». Swiss Knife подпишет пакет на устройстве и откроет системное окно PassKit. Подтвердите добавление там. Для смены картинки сохраните новое оформление того же проекта и снова нажмите «Добавить в Wallet». При перевыпуске используйте тот же Pass Type ID. [Системное подтверждение PassKit](https://developer.apple.com/documentation/passkit/pkaddpassesviewcontroller) · [Обновление пропуска](https://developer.apple.com/documentation/walletpasses/building-a-pass)
4. Для удаления ключа откройте «Данные эмитента и сертификат» → «Удалить сертификат и ключ». Фото и уже добавленные пропуска сохранятся. Для замены просроченного сертификата удалите старый ключ из приложения и настройте новый сертификат того же Pass Type ID.

Фотография оформляет пропуск с реальным назначением. Без сертификата или данных эмитента доступны локальное редактирование и экспорт исходных ресурсов. [Требования Apple к пропускам, приложение 5](https://developer.apple.com/support/terms/apple-developer-program-license-agreement/)

## Резервный путь с подписью на Windows

1. Нажмите «Экспорт проекта для эмитента» и сохраните ZIP. В нём находятся `project.json` со стабильным номером проекта и PNG для `posterGeneric` в масштабах 1×, 2× и 3×. Размеры `artwork.png`, `artwork@2x.png` и `artwork@3x.png` составляют 358×448, 716×896 и 1074×1344 пикселей. Apple Wallet отображает это оформление с iOS 27. [Руководство по оформлению Wallet](https://developer.apple.com/design/human-interface-guidelines/wallet/) · [Poster Generic](https://developer.apple.com/documentation/walletpasses/creating-a-poster-generic-pass)
2. Используйте свой зарегистрированный Pass Type ID и сертификат Apple для реального пропуска вашего проекта или организации. Нужны правдивое назначение пропуска, имя эмитента, адрес, телефон и электронная почта для обращений. Если у фото нет самостоятельного назначения в пропуске, его можно хранить и экспортировать как локальное оформление. Возможность выпуска декоративной карты сама по себе не подтверждена. [Требования Apple к пропускам, приложение 5](https://developer.apple.com/support/terms/apple-developer-program-license-agreement/) · [Регистрация Pass Type ID и сертификата](https://developer.apple.com/help/account/capabilities/create-wallet-identifiers-and-certificates/)
3. Создайте на своём компьютере `issuer.json` в UTF-8 и заполните поля своими данными. Для надписи на лицевой стороне используется `title`. Назначение, имя и контакты эмитента появятся в деталях пропуска. Подготовьте собственные иконки `icon.png`, `icon@2x.png` и `icon@3x.png` размером 38×38, 76×76 и 114×114 пикселей. Используйте PNG без чересстрочной развёртки.

```json
{
  "passTypeIdentifier": "",
  "teamIdentifier": "",
  "organizationName": "",
  "title": "",
  "purpose": "",
  "issuerAddress": "",
  "issuerPhone": "",
  "issuerEmail": ""
}
```

Для подготовки достаточно Python 3.9 или новее. Из корня репозитория запустите в PowerShell, подставив свои пути. Папка `pass-source` должна быть новой.

```powershell
python scripts/wallet_photo.py prepare `
  --project 'C:\WalletWork\SwissKnife-WalletPhoto.zip' `
  --issuer 'C:\WalletWork\issuer.json' `
  --icons 'C:\WalletWork\icons' `
  --output 'C:\WalletWork\pass-source'
```

Результат подготовки содержит `pass.json` и ресурсы. Для подписи укажите сертификат Pass Type ID, соответствующий закрытый ключ, промежуточный сертификат Apple WWDR G4 и Apple Root CA (в каталоге Apple — Apple Inc. Root). Все четыре файла передаются в PEM. Если сертификат скачан в DER, его можно конвертировать командой `openssl x509 -inform DER -in файл.cer -out файл.pem`. Для зашифрованного PEM-ключа OpenSSL запросит пароль в терминале. Держите ключ и рабочие данные издателя вне репозитория. [Сертификаты Apple](https://www.apple.com/certificateauthority/) · [Формат подписи пакета](https://developer.apple.com/documentation/walletpasses/building-a-pass)

```powershell
python scripts/wallet_photo.py sign `
  --source 'C:\WalletWork\pass-source' `
  --certificate 'C:\WalletWork\certs\pass.pem' `
  --key 'C:\WalletWork\certs\issuer-key.pem' `
  --wwdr 'C:\WalletWork\certs\wwdr.pem' `
  --root 'C:\WalletWork\certs\apple-root.pem' `
  --openssl 'C:\Program Files\Git\usr\bin\openssl.exe' `
  --output 'C:\WalletWork\photo.pkpass'
```

Путь к OpenSSL зависит от установки. Если `openssl` доступен в PATH, параметр `--openssl` можно опустить. Скрипт проверяет цепочку сертификата и соответствие Pass Type ID и Team ID, создаёт манифест, отсоединённую подпись CMS и итоговый `.pkpass`. Подготовка и подпись идут локально.

## Добавление и смена оформления в Wallet

1. Перенесите подписанный `.pkpass` на своё устройство. В «Фотокарте Wallet» выберите «Открыть подписанный .pkpass». Swiss Knife сопоставит серийный номер и три изображения с сохранённым проектом и откроет системное подтверждение PassKit. Подтвердите добавление и проверьте пропуск в Wallet. [Системное подтверждение PassKit](https://developer.apple.com/documentation/passkit/pkaddpassesviewcontroller)
2. Для смены изображения сохраните новую версию в том же проекте и повторите экспорт, подготовку, подпись и открытие. Используйте тот же Pass Type ID и Team ID. Номер проекта сохраняется. Wallet использует Pass Type ID и серийный номер для идентификации перевыпущенного пропуска. [Идентичность и обновление пропуска](https://developer.apple.com/documentation/walletpasses/building-a-pass)
3. Чтобы убрать сам пропуск, откройте его в Wallet и выберите удаление там. Локальное оформление удаляется отдельно в Swiss Knife.
