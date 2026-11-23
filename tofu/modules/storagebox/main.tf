resource "hcloud_storage_box" "this" {
  name             = var.name
  storage_box_type = var.storage_box_type
  location         = var.location
  password         = var.password

  ssh_keys = var.ssh_keys

  delete_protection = true

  access_settings = {
    ssh_enabled          = var.access_settings.ssh_enabled
    reachable_externally = var.access_settings.reachable_externally
    samba_enabled        = var.access_settings.samba_enabled
    webdav_enabled       = var.access_settings.webdav_enabled
    zfs_enabled          = var.access_settings.zfs_enabled
  }

  snapshot_plan = {
    max_snapshots = 10
    hour          = 6
    minute        = 0
    day_of_week   = 1
  }

  lifecycle {
    ignore_changes  = [ssh_keys]
    prevent_destroy = true
  }
}

# var.subaccounts is sensitive as a whole, because every entry carries a
# password -- and OpenTofu refuses a sensitive for_each, since the keys would
# surface in resource addresses anyway. Project out the fields that are not
# secret so they can drive for_each and be read plainly in plan output; the
# password is looked up from the sensitive variable at the point of use below.
locals {
  subaccount_config = {
    for name, sa in nonsensitive(var.subaccounts) : name => {
      home_directory  = sa.home_directory
      access_settings = sa.access_settings
    }
  }
}

resource "hcloud_storage_box_subaccount" "this" {
  for_each = local.subaccount_config

  storage_box_id = hcloud_storage_box.this.id
  description    = each.key
  password       = var.subaccounts[each.key].password
  home_directory = each.value.home_directory

  access_settings = {
    ssh_enabled          = coalesce(try(each.value.access_settings.ssh_enabled, null), var.access_settings.ssh_enabled)
    reachable_externally = coalesce(try(each.value.access_settings.reachable_externally, null), var.access_settings.reachable_externally)
    samba_enabled        = coalesce(try(each.value.access_settings.samba_enabled, null), var.access_settings.samba_enabled)
    webdav_enabled       = coalesce(try(each.value.access_settings.webdav_enabled, null), var.access_settings.webdav_enabled)
  }

}
