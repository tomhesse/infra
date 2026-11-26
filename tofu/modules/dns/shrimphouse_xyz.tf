resource "scaleway_domain_registration" "shrimphouse_xyz" {
  domain_names = ["shrimphouse.xyz"]
  auto_renew   = true
  dnssec       = true

  owner_contact_id = var.owner_contact_id

  lifecycle {
    prevent_destroy = true
  }
}

resource "scaleway_domain_record" "shrimphouse_xyz_ns_root_0" {
  dns_zone = "shrimphouse.xyz"
  type     = "NS"
  data     = "ns0.dom.scw.cloud."
  ttl      = 86400
}

resource "scaleway_domain_record" "shrimphouse_xyz_ns_root_1" {
  dns_zone = "shrimphouse.xyz"
  type     = "NS"
  data     = "ns1.dom.scw.cloud."
  ttl      = 86400
}

resource "scaleway_domain_record" "shrimphouse_xyz_a_vpn" {
  dns_zone = "shrimphouse.xyz"
  type     = "A"
  name     = "vpn"
  data     = "31.172.13.60"
  ttl      = 3600
}

resource "scaleway_domain_record" "shrimphouse_xyz_aaaa_vpn" {
  dns_zone = "shrimphouse.xyz"
  type     = "AAAA"
  name     = "vpn"
  data     = "2a00:c380:e004:19b0::"
  ttl      = 3600
}

resource "scaleway_domain_record" "shrimphouse_xyz_caa_root_issue" {
  dns_zone = "shrimphouse.xyz"
  type     = "CAA"
  data     = "0 issue \"letsencrypt.org\""
  ttl      = 3600
}

resource "scaleway_domain_record" "shrimphouse_xyz_caa_root_issuewild" {
  dns_zone = "shrimphouse.xyz"
  type     = "CAA"
  data     = "0 issuewild \"letsencrypt.org\""
  ttl      = 3600
}

resource "scaleway_domain_record" "shrimphouse_xyz_caa_root_iodef" {
  dns_zone = "shrimphouse.xyz"
  type     = "CAA"
  data     = "0 iodef \"mailto:hostmaster@shrimphouse.xyz\""
  ttl      = 3600
}

resource "scaleway_domain_record" "shrimphouse_xyz_txt_root_spf" {
  dns_zone = "shrimphouse.xyz"
  type     = "TXT"
  data     = "v=spf1 include:mailbox.org ~all"
  ttl      = 3600
}

resource "scaleway_domain_record" "shrimphouse_xyz_txt_mailbox_verification" {
  dns_zone = "shrimphouse.xyz"
  type     = "TXT"
  name     = "84f18801657f421ae1e16d6e239f3f051a002364"
  data     = "09e32be0c12d7b431e815b9d1d04045154ab71e6"
  ttl      = 3600
}

resource "scaleway_domain_record" "shrimphouse_xyz_mx_root_1" {
  dns_zone = "shrimphouse.xyz"
  type     = "MX"
  data     = "mxext1.mailbox.org."
  priority = 10
  ttl      = 3600
}

resource "scaleway_domain_record" "shrimphouse_xyz_mx_root_2" {
  dns_zone = "shrimphouse.xyz"
  type     = "MX"
  data     = "mxext2.mailbox.org."
  priority = 10
  ttl      = 3600
}

resource "scaleway_domain_record" "shrimphouse_xyz_mx_root_3" {
  dns_zone = "shrimphouse.xyz"
  type     = "MX"
  data     = "mxext3.mailbox.org."
  priority = 10
  ttl      = 3600
}

resource "scaleway_domain_record" "shrimphouse_xyz_mx_root_4" {
  dns_zone = "shrimphouse.xyz"
  type     = "MX"
  data     = "mxext4.mailbox.org."
  priority = 10
  ttl      = 3600
}

resource "scaleway_domain_record" "shrimphouse_xyz_cname_dkim_mbo0001" {
  dns_zone = "shrimphouse.xyz"
  type     = "CNAME"
  name     = "mbo0001._domainkey"
  data     = "mbo0001._domainkey.mailbox.org."
  ttl      = 3600
}

resource "scaleway_domain_record" "shrimphouse_xyz_cname_dkim_mbo0002" {
  dns_zone = "shrimphouse.xyz"
  type     = "CNAME"
  name     = "mbo0002._domainkey"
  data     = "mbo0002._domainkey.mailbox.org."
  ttl      = 3600
}

resource "scaleway_domain_record" "shrimphouse_xyz_cname_dkim_mbo0003" {
  dns_zone = "shrimphouse.xyz"
  type     = "CNAME"
  name     = "mbo0003._domainkey"
  data     = "mbo0003._domainkey.mailbox.org."
  ttl      = 3600
}

resource "scaleway_domain_record" "shrimphouse_xyz_cname_dkim_mbo0004" {
  dns_zone = "shrimphouse.xyz"
  type     = "CNAME"
  name     = "mbo0004._domainkey"
  data     = "mbo0004._domainkey.mailbox.org."
  ttl      = 3600
}

resource "scaleway_domain_record" "shrimphouse_xyz_txt_dmarc" {
  dns_zone = "shrimphouse.xyz"
  type     = "TXT"
  name     = "_dmarc"
  data     = "v=DMARC1;p=reject;rua=mailto:postmaster@shrimphouse.xyz"
  ttl      = 3600
}

# Transactional Email (mail.shrimphouse.xyz)

resource "scaleway_domain_record" "shrimphouse_xyz_txt_mail_spf" {
  dns_zone = "shrimphouse.xyz"
  type     = "TXT"
  name     = "mail"
  data     = var.tem.spf_value
  ttl      = 3600
}

resource "scaleway_domain_record" "shrimphouse_xyz_txt_mail_dkim" {
  dns_zone = "shrimphouse.xyz"
  type     = "TXT"
  name     = var.tem.dkim_name
  data     = var.tem.dkim_config
  ttl      = 3600
}

resource "scaleway_domain_record" "shrimphouse_xyz_mx_mail" {
  dns_zone = "shrimphouse.xyz"
  type     = "MX"
  name     = "mail"
  data     = var.tem.mx_config
  priority = var.tem.mx_priority
  ttl      = 3600
}

resource "scaleway_domain_record" "shrimphouse_xyz_cname_cloud" {
  dns_zone = "shrimphouse.xyz"
  type     = "CNAME"
  name     = "cloud"
  data     = "nx99431.your-storageshare.de."
  ttl      = 3600
}

resource "scaleway_domain_record" "shrimphouse_xyz_txt_mail_dmarc" {
  dns_zone = "shrimphouse.xyz"
  type     = "TXT"
  name     = var.tem.dmarc_name
  # Deliberately not var.tem.dmarc_config: Scaleway generates p=none, and a record at
  # this subdomain terminates DMARC policy discovery, so it overrides — not inherits —
  # the root zone's p=reject.
  data = "v=DMARC1;p=reject;rua=mailto:postmaster@shrimphouse.xyz"
  ttl  = 3600
}
