import 'auth_repository.dart';

/// 都道府県（北から順）。住所の入力・CSVの読み取りで、この表記だけを受け付ける
const List<String> kPrefectures = [
  '北海道',
  '青森県',
  '岩手県',
  '宮城県',
  '秋田県',
  '山形県',
  '福島県',
  '茨城県',
  '栃木県',
  '群馬県',
  '埼玉県',
  '千葉県',
  '東京都',
  '神奈川県',
  '新潟県',
  '富山県',
  '石川県',
  '福井県',
  '山梨県',
  '長野県',
  '岐阜県',
  '静岡県',
  '愛知県',
  '三重県',
  '滋賀県',
  '京都府',
  '大阪府',
  '兵庫県',
  '奈良県',
  '和歌山県',
  '鳥取県',
  '島根県',
  '岡山県',
  '広島県',
  '山口県',
  '徳島県',
  '香川県',
  '愛媛県',
  '高知県',
  '福岡県',
  '佐賀県',
  '長崎県',
  '熊本県',
  '大分県',
  '宮崎県',
  '鹿児島県',
  '沖縄県',
];

const int kMaxCityLength = 50;

/// 全角の数字を半角にして、数字以外を取り除く（「373-0000」「３７３−００００」→ 3730000）
String postalCodeDigits(String value) {
  final buffer = StringBuffer();
  for (final code in value.runes) {
    if (code >= 0x30 && code <= 0x39) {
      buffer.writeCharCode(code);
    } else if (code >= 0xFF10 && code <= 0xFF19) {
      buffer.writeCharCode(code - 0xFF10 + 0x30);
    }
  }
  return buffer.toString();
}

/// CSV用。表計算ソフトが先頭の0を落とした 5〜6 桁の郵便番号は、0を補って7桁に戻す
String normalizeCsvPostalCode(String value) {
  final digits = postalCodeDigits(value);
  if (digits.length >= 5 && digits.length < 7) return digits.padLeft(7, '0');
  return digits;
}

/// 郵便番号の入力チェック（必須。数字7桁）
void validatePostalCode(String digits) {
  if (digits.isEmpty) {
    throw const InvalidUserInputException('郵便番号を入力してください');
  }
  if (!RegExp(r'^[0-9]{7}$').hasMatch(digits)) {
    throw const InvalidUserInputException('郵便番号は数字7桁（例: 3730000）で入力してください');
  }
}

/// 都道府県の入力チェック（必須。[kPrefectures] のどれか）
void validatePrefecture(String value) {
  if (value.trim().isEmpty) {
    throw const InvalidUserInputException('都道府県を選択してください');
  }
  if (!kPrefectures.contains(value.trim())) {
    throw const InvalidUserInputException(
      '都道府県は「群馬県」「東京都」のように、都・道・府・県まで入力してください',
    );
  }
}

/// 市区町村の入力チェック（必須）
void validateCity(String value) {
  final text = value.trim();
  if (text.isEmpty) {
    throw const InvalidUserInputException('市区町村を入力してください');
  }
  if (text.length > kMaxCityLength) {
    throw const InvalidUserInputException('市区町村は$kMaxCityLength文字以内で入力してください');
  }
}

/// 番地以降の住所の入力チェック（必須。建物名・部屋番号を含めてよい）
void validateAddressRest(String value) {
  if (value.trim().isEmpty) {
    throw const InvalidUserInputException('番地以降の住所を入力してください');
  }
}

/// 郵便番号（数字7桁）を「373-0000」の形にする。7桁でなければそのまま返す
String formatPostalCode(String digits) => digits.length == 7
    ? '${digits.substring(0, 3)}-${digits.substring(3)}'
    : digits;

/// 入力された住所の各欄を、DB の「住所」1項目に合体させる（例: 〒373-0000 群馬県太田市あいう町1-2-3）。
///
/// どれかが正しくなければ [InvalidUserInputException]。合体したあとの長さもチェックする
String composeAddress({
  required String postalCode,
  required String prefecture,
  required String city,
  required String rest,
}) {
  final digits = postalCodeDigits(postalCode);
  validatePostalCode(digits);
  validatePrefecture(prefecture);
  validateCity(city);
  validateAddressRest(rest);
  final address =
      '〒${formatPostalCode(digits)} ${prefecture.trim()}${city.trim()}${rest.trim()}';
  validateAddress(address);
  return address;
}
