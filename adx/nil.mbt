///|
/// The strict and legacy 3.1.8 schemas mark these RECORD values optional.
/// A nil field carries no ADIF value; the codec normalizes it to absence.
let nillable_record_fields : Set[String] = Set([
  "ADDRESS", "ADDRESS_INTL", "APP", "CALL", "CHECK", "CLASS", "COMMENT", "COMMENT_INTL",
  "CONTACTED_OP", "CONTEST_ID", "COUNTRY", "COUNTRY_INTL", "EMAIL", "EQ_CALL", "GUEST_OP",
  "IOTA_ISLAND_ID", "MS_SHOWER", "MY_ANTENNA", "MY_ANTENNA_INTL", "MY_CITY", "MY_CITY_INTL",
  "MY_IOTA_ISLAND_ID", "MY_NAME", "MY_NAME_INTL", "MY_POSTAL_CODE", "MY_POSTAL_CODE_INTL",
  "MY_RIG", "MY_RIG_INTL", "MY_SIG", "MY_SIG_INFO", "MY_SIG_INFO_INTL", "MY_SIG_INTL",
  "MY_STREET", "MY_STREET_INTL", "MY_USACA_COUNTIES", "NAME", "NAME_INTL", "NOTES",
  "NOTES_INTL", "OPERATOR", "OWNER_CALLSIGN", "PFX", "PRECEDENCE", "PUBLIC_KEY",
  "QSLMSG", "QSLMSG_INTL", "QSLMSG_RCVD", "QSL_VIA", "QTH", "QTH_INTL", "REGION",
  "RIG", "RIG_INTL", "RST_RCVD", "RST_SENT", "SAT_MODE", "SAT_NAME", "SIG", "SIG_INFO",
  "SIG_INFO_INTL", "SIG_INTL", "SILENT_KEY", "SKCC", "SRX_STRING", "STATION_CALLSIGN",
  "STX", "STX_STRING", "SUBMODE", "TEN_TEN", "USACA_COUNTIES", "VE_PROV", "WEB",
])

///|
let schema_instance_uri : String = "http://www.w3.org/2001/XMLSchema-instance"

///|
fn nil_value(value : String, line : Int32) -> Bool raise AdxError {
  match value.trim(chars=" \t\n\r").to_owned() {
    "true" | "1" => true
    "false" | "0" => false
    _ => raise InvalidAdx(line, 1, "invalid XML Schema instance nil boolean")
  }
}
