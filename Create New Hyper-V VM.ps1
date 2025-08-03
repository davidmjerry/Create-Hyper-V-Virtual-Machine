# ----------- CONFIGURABLE VARIABLES (DEFAULTS) -----------
$VMName      = "ScriptTest13"
$VMvCPUCount = 1                                  # Number of vCPUs
$VMMemoryMB  = 4096                               # Amount of RAM in MB (static)
$VHDSizeGB   = 40                                 # Fixed disk size in GB
$VHDPath     = (Get-VMHost).VirtualHardDiskPath   # Where to store the VHDX
$VMPath      = (Get-VMHost).VirtualMachinePath    # Where to store the VM files
$SwitchName  = "Default Switch"                   # Change to your vSwitch name
$TPM         = $false                              # TPM creation disabled
# ---------------------------------------------------------

# Function to Add the DVD drive with an ISO file, and change the boot order
Function ImportISO($isoFile) {
    # Attach the ISO
    Add-VMDvdDrive -VMName $VMName -Path $isoFile -ErrorAction Stop

    # Get DVD SCSI controller and location
    $dvdDrive = Get-VMDvdDrive -VMName $VMName
    $dvdController = $dvdDrive.ControllerNumber
    $dvdLocation   = $dvdDrive.ControllerLocation

    Write-Host $dvdDrive.ControllerNumber
    Write-Host $dvdDrive.ControllerLocation
    
    # Get firmware boot order
    $firmware = Get-VMFirmware -VMName $VMName
    $bootOrder = $firmware.BootOrder
    
    # Identify DVD in boot order by matching SCSI address
    $dvdBoot = $bootOrder | Where-Object {
        $_.FirmwarePath -match "Scsi\($dvdController,$dvdLocation\)"
    }
    $restBoot = $bootOrder | Where-Object {
        $_.FirmwarePath -notmatch "Scsi\($dvdController,$dvdLocation\)"
    }
    
    # Set new boot order: DVD first
    if ($dvdBoot) {
        $flatBootOrder = @()
        $flatBootOrder += $dvdBoot
        $flatBootOrder += $restBoot
        
        Set-VMFirmware -VMName $VMName -BootOrder $flatBootOrder

        Write-Host "DVD set as first boot device."
    } else {
        Write-Warning "Could not find DVD drive in firmware boot order."
    }
}

# Get maximum number of available vCPUs on this host
$logicalProcessors = (Get-WmiObject -Class Win32_Processor | Measure-Object -Property NumberOfLogicalProcessors -Sum).Sum

# Prompt user
$userInputVMName = Read-Host "Name your VM"
$userInputVMvCPUCount = [int](Read-Host "Number of vCPUs? (default = $VMvCPUCount, max = $logicalProcessors)")
$userInputVMMemoryMB = [int](Read-Host "How much memory? (default = $VMMemoryMB MB)")
$userInputVHDSizeGB = [int](Read-Host "Specify disk storage capacity (default = $VHDSizeGB GB)")
$userInputVMPath = Read-Host "Choose a folder for your VM (default = $VMPath)"
$userInputVHDPath = Read-Host "Choose a folder for the VHD (default = $VHDPath)"
$userInputSwitchName = Read-Host "Enter the name of the virtual switch to connect the VM to (default = $SwitchName)"
$userInputTPM = Read-Host "Attach TPM? (y or leave blank)"

# Update variables if different
if (-not $userInputVMName -eq "")      { $VMName = $userInputVMName }
if (-not $userInputVMvCPUCount -eq 0)  { $VMvCPUCount = $userInputVMvCPUCount }
if (-not $userInputVMMemoryMB -eq 0)   { $VMMemoryMB = $userInputVMMemoryMB }
if (-not $userInputVHDSizeGB -eq 0)    { $VHDSizeGB = $userInputVHDSizeGB }
if (-not $userInputVMPath -eq "")      { $VMPath = $userInputVMPath }
if (-not $userInputVHDPath -eq "")     { $VHDPath = $userInputVHDPath }
if (-not $userInputSwitchName -eq "")  { $SwitchName = $userInputSwitchName }
if ($userInputTPM -eq "y")             { $TPM = $true }

Write-Host "`nBeginning creation of $VMName..."

# Convert size values to expected units
$VHDSizeBytes = $VHDSizeGB * 1GB  # 1GB = 1024*1024*1024 bytes in PowerShell
$VMMemoryBytes = $VMMemoryMB * 1MB

# Create the VM folders if they don't exist
if (-not (Test-Path $VMPath)) { New-Item -ItemType Directory -Path $VMPath | Out-Null }
if (-not (Test-Path $VHDPath)) { New-Item -ItemType Directory -Path $VHDPath | Out-Null }

# Join folder and VM Name
$VHDPath = Join-Path -Path $VHDPath -ChildPath "$VMName.vhdx"

# Create a fixed-size VHDX
New-VHD -Path $VHDPath -SizeBytes (${VHDSizeBytes}) -Fixed

# Create the VM (with no dynamic memory)
New-VM -Name $VMName -Generation 2 -MemoryStartupBytes (${VMMemoryBytes}) -VHDPath $VHDPath -Path $VMPath -SwitchName $SwitchName

# Set number of vCPUs
Set-VMProcessor -VMName $VMName -Count $VMvCPUCount

# Set static memory (disable dynamic memory)
Set-VMMemory -VMName $VMName -DynamicMemoryEnabled $false

# Enable TPM
if ($TPM) { 
    # Enable TPM support (creates a virtual key protector if needed)
    Set-VMKeyProtector -VMName $VMName -NewLocalKeyProtector
    Enable-VMTPM -VMName $VMName }

Write-Host "`nVM '$VMName' created with $VMvCPUCount vCPUs, $VMMemoryMB MB RAM (static) and $VHDSizeGB GB fixed disk at $VHDPath" -ForegroundColor Green
Write-Host "`nScanning for ISO images...`n"
# Get all fixed local drives
$drives = Get-PSDrive -PSProvider FileSystem | Where-Object { $_.Free -gt 0 -and $_.Root -match "^[A-Z]:\\$" }

$isoFiles = @()
foreach ($drive in $drives) {
    try {
        $isoFiles += Get-ChildItem -Path $drive.Root -Filter *.iso -Recurse -ErrorAction SilentlyContinue
    } catch {
        # Ignore access-denied or other errors
    }
}

if ($isoFiles.Count -eq 0) {
    Write-Host "No ISOs found on any drive."
    $isoPath = Read-Host "Would you like to attach an ISO? (Enter full path or Ctrl+C to quit)"
} else {
    # Number the ISOs
    $isoDict = @{}
    for ($i = 0; $i -lt $isoFiles.Count; $i++) {
        $num = $i + 1
        $isoDict[$num] = $isoFiles[$i].FullName
        Write-Host "$num. $($isoFiles[$i].FullName)"
    }

    # Prompt user to select one
    do {
        $selection = Read-Host "Would you like to attach an ISO? (Enter number or Ctrl+C to quit)"
        $valid = $selection -as [int] -and $isoDict.ContainsKey([int]$selection)
        if (-not $valid) { Write-Host "Invalid selection. Please try again." -ForegroundColor Yellow }
    } until ($valid)

    $isoPath = $isoDict[[int]$selection]
}

ImportISO($isoPath)

Write-Host "`nSelected ISO path:`n$isoPath"