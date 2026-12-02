build {
  sources = ["source.azure-arm.image"]
  name = "windows-2025-vs2026"

  provisioner "powershell" {
    scripts = ["${path.root}/../scripts/build/Start-Diagnostics.ps1"]
  }

  provisioner "powershell" {
    inline = [
      "New-Item -Path ${var.image_folder} -ItemType Directory -Force",
      "New-Item -Path ${var.temp_dir} -ItemType Directory -Force"
    ]
  }

  provisioner "file" {
    destination = "${var.image_folder}\\"
    sources     = [
      "${path.root}/../assets",
      "${path.root}/../scripts",
      "${path.root}/../toolsets"
    ]
  }

  provisioner "file" {
    destination = "${var.image_folder}\\scripts\\docs-gen\\"
    source      = "${path.root}/../../../helpers/software-report-base"
  }

  provisioner "powershell" {
    inline = [
      "Move-Item '${var.image_folder}\\assets\\post-gen' 'C:\\post-generation'",
      "Remove-Item -Recurse '${var.image_folder}\\assets'",
      "Move-Item '${var.image_folder}\\scripts\\docs-gen' '${var.image_folder}\\SoftwareReport'",
      "Move-Item '${var.image_folder}\\scripts\\helpers' '${var.helper_script_folder}\\ImageHelpers'",
      "New-Item -Type Directory -Path '${var.helper_script_folder}\\TestsHelpers\\'",
      "Move-Item '${var.image_folder}\\scripts\\tests\\Helpers.psm1' '${var.helper_script_folder}\\TestsHelpers\\TestsHelpers.psm1'",
      "Move-Item '${var.image_folder}\\scripts\\tests' '${var.image_folder}\\tests'",
      "Remove-Item -Recurse '${var.image_folder}\\scripts'",
      "Move-Item '${var.image_folder}\\toolsets\\toolset-2025-vs2026.json' '${var.image_folder}\\toolset.json'",
      "Remove-Item -Recurse '${var.image_folder}\\toolsets'"
    ]
  }

  provisioner "windows-shell" {
    inline = [
      "net user ${var.install_user} ${var.install_password} /add /passwordchg:no /passwordreq:yes /active:yes /Y",
      "net localgroup Administrators ${var.install_user} /add",
      "winrm set winrm/config/service/auth @{Basic=\"true\"}",
      "winrm get winrm/config/service/auth"
    ]
  }

  provisioner "powershell" {
    inline = ["if (-not ((net localgroup Administrators) -contains '${var.install_user}')) { exit 1 }"]
  }

  provisioner "powershell" {
    elevated_password = "${var.install_password}"
    elevated_user     = "${var.install_user}"
    inline            = ["bcdedit.exe /set TESTSIGNING ON"]
  }

  provisioner "powershell" {
    environment_vars = ["IMAGE_VERSION=${var.image_version}", "IMAGE_OS=${var.image_os}", "AGENT_TOOLSDIRECTORY=${var.agent_tools_directory}", "IMAGEDATA_FILE=${var.imagedata_file}", "IMAGE_FOLDER=${var.image_folder}", "TEMP_DIR=${var.temp_dir}", "INSTALL_VS_2026=true"]
    execution_policy = "unrestricted"
    scripts          = [
      "${path.root}/../scripts/build/Configure-WindowsDefender.ps1",
      "${path.root}/../scripts/build/Configure-PowerShell.ps1",
      "${path.root}/../scripts/build/Install-PowerShellModules.ps1",
      "${path.root}/../scripts/build/Install-WSL2.ps1"
    ]
  }

  provisioner "powershell" {
    pause_before     = "30s"
    environment_vars = ["DIAG_LABEL=probe-1", "DIAG_MODULES=true"]
    scripts          = ["${path.root}/../scripts/build/Dump-Diagnostics.ps1"]
  }

  provisioner "powershell" {
    pause_before     = "30s"
    environment_vars = ["DIAG_LABEL=probe-2"]
    scripts          = ["${path.root}/../scripts/build/Dump-Diagnostics.ps1"]
  }

  provisioner "powershell" {
    pause_before     = "30s"
    environment_vars = ["DIAG_LABEL=probe-3"]
    scripts          = ["${path.root}/../scripts/build/Dump-Diagnostics.ps1"]
  }

  provisioner "powershell" {
    pause_before     = "30s"
    environment_vars = ["DIAG_LABEL=probe-4"]
    scripts          = ["${path.root}/../scripts/build/Dump-Diagnostics.ps1"]
  }

  provisioner "powershell" {
    pause_before     = "30s"
    environment_vars = ["DIAG_LABEL=probe-5"]
    scripts          = ["${path.root}/../scripts/build/Dump-Diagnostics.ps1"]
  }

  provisioner "powershell" {
    pause_before     = "30s"
    environment_vars = ["DIAG_LABEL=probe-6"]
    scripts          = ["${path.root}/../scripts/build/Dump-Diagnostics.ps1"]
  }

  provisioner "powershell" {
    pause_before     = "30s"
    environment_vars = ["DIAG_LABEL=probe-7"]
    scripts          = ["${path.root}/../scripts/build/Dump-Diagnostics.ps1"]
  }

  provisioner "powershell" {
    pause_before     = "30s"
    environment_vars = ["DIAG_LABEL=probe-8"]
    scripts          = ["${path.root}/../scripts/build/Dump-Diagnostics.ps1"]
  }

  provisioner "powershell" {
    pause_before     = "30s"
    environment_vars = ["DIAG_LABEL=probe-9"]
    scripts          = ["${path.root}/../scripts/build/Dump-Diagnostics.ps1"]
  }

  provisioner "powershell" {
    pause_before     = "30s"
    environment_vars = ["DIAG_LABEL=probe-10", "DIAG_MODULES=true", "DIAG_FINAL=true"]
    scripts          = ["${path.root}/../scripts/build/Dump-Diagnostics.ps1"]
  }

  provisioner "powershell" {
    inline = [
      "if( Test-Path $env:SystemRoot\\System32\\Sysprep\\unattend.xml ){ rm $env:SystemRoot\\System32\\Sysprep\\unattend.xml -Force}",
      "& $env:SystemRoot\\System32\\Sysprep\\Sysprep.exe /oobe /generalize /mode:vm /quiet /quit",
      "while($true) { $imageState = Get-ItemProperty HKLM:\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Setup\\State | Select ImageState; if($imageState.ImageState -ne 'IMAGE_STATE_GENERALIZE_RESEAL_TO_OOBE') { Write-Output $imageState.ImageState; Start-Sleep -s 10 } else { break } }"
    ]
  }

}
