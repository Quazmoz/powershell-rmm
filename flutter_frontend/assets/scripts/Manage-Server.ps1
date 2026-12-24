# Manage-Server.ps1
# This script is designed to be called from an external application (like Flutter)
# It performs actions on a target server and outputs results as JSON.

[CmdletBinding()]
param (
    [Parameter(Mandatory=$false)] # TargetServer is not mandatory for ScanNetwork action
    [string]$TargetServer,

    [Parameter(Mandatory=$true)]
    [ValidateSet("Reboot", "Update", "Status", "ScanNetwork")] # Added ScanNetwork
    [string]$Action,

    [Parameter(Mandatory=$false)] # New parameter for the ScanNetwork action
    [string]$IPRange, # e.g., "192.168.1.1-192.168.1.10"

    [Parameter(Mandatory=$false)]
    [System.Management.Automation.PSCredential]$Credential # Optional, for remoting
)

# Function to output consistent JSON
function Write-JsonOutput {
    param (
        [bool]$Success,
        [string]$Message,
        [string]$Status, # Optional new status for the server
        [object]$Data    # Optional additional data (e.g., list of servers)
    )
    $output = @{
        success = $Success
        message = $Message
    }
    if ($PSBoundParameters.ContainsKey('Status') -and $Status) {
        $output.status = $Status
    }
    if ($PSBoundParameters.ContainsKey('Data') -and $Data) {
        $output.data = $Data 
    }
    # Increased depth just in case data is nested, though not strictly needed for a flat list.
    Write-Output ($output | ConvertTo-Json -Compress -Depth 5)
}

# Helper function to convert IP range string (e.g., "192.168.1.1-192.168.1.3") to an array of IP addresses
function Convert-IPRangeToAddresses {
    param (
        [Parameter(Mandatory=$true)]
        [string]$RangeString
    )
    try {
        if ($RangeString -match '^\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}-\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}$') {
            $startIPStr, $endIPStr = $RangeString.Split('-')
            $startIPBytes = [System.Net.IPAddress]::Parse($startIPStr).GetAddressBytes()
            $endIPBytes = [System.Net.IPAddress]::Parse($endIPStr).GetAddressBytes()

            # Convert to unsigned integers for comparison and iteration
            # PowerShell handles large numbers, but direct byte manipulation is more common in other languages.
            # For simplicity here, we'll convert to a long representation.
            # Big-endian conversion
            [array]::Reverse($startIPBytes) 
            [array]::Reverse($endIPBytes)
            $startIPInt = [System.BitConverter]::ToUInt32($startIPBytes, 0)
            $endIPInt = [System.BitConverter]::ToUInt32($endIPBytes, 0)

            if ($startIPInt -gt $endIPInt) {
                Write-Error "Start IP address is greater than End IP address in range: $RangeString"
                return @()
            }

            $ipAddresses = New-Object System.Collections.Generic.List[string]
            for ($i = $startIPInt; $i -le $endIPInt; $i++) {
                $currentIPBytes = [System.BitConverter]::GetBytes($i)
                [array]::Reverse($currentIPBytes) # Back to network byte order
                $ipAddresses.Add(([System.Net.IPAddress]$currentIPBytes).ToString())
            }
            return $ipAddresses
        } elseif ($RangeString -match '^\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}/\d{1,2}$') {
            # CIDR notation - basic parsing, for more robust use a dedicated module or more complex logic
            Write-Warning "CIDR notation parsing is basic. For complex scenarios, consider a dedicated IP math module."
            $network = [System.Net.IPNetwork]::Parse($RangeString)
            $ipAddresses = New-Object System.Collections.Generic.List[string]
            # This gets all usable IPs, excluding network and broadcast for typical /24, etc.
            # For a /32, it would be just the one IP. For /31, two IPs.
            # The IPNetwork object from a module would be better. This is a placeholder.
            # For simplicity, if it's a single IP (e.g. /32), just return that.
            if ($network.Cidr -eq 32) {
                $ipAddresses.Add($network.Network.ToString())
            } else {
                 # This is a simplification. A full CIDR expansion is more complex.
                 # For now, we'll just return the network address as a placeholder if not /32
                 Write-Warning "Only /32 CIDR is fully supported for IP list generation in this basic version. For other CIDRs, only the network address might be processed or it might fail."
                 $ipAddresses.Add($network.Network.ToString()) # Placeholder
                 # A proper implementation would iterate from $network.Network to $network.Broadcast
            }
            return $ipAddresses
        } else {
            Write-Error "Invalid IP range format: $RangeString. Use 'startIP-endIP' or 'network/CIDR'."
            return @()
        }
    } catch {
        Write-Error "Error parsing IP range '$RangeString': $($_.Exception.Message)"
        return @()
    }
}


# --- Action: Scan Network for WinRM accessible servers ---
function Discover-WinRmServers {
    param (
        [Parameter(Mandatory=$true)]
        [string]$Range, # e.g., "192.168.1.1-192.168.1.10" or "192.168.1.0/24"

        [Parameter(Mandatory=$false)]
        [System.Management.Automation.PSCredential]$Cred
    )
    Write-Host "Starting network scan for WinRM servers in range: $Range"
    $availableServers = New-Object System.Collections.Generic.List[string]
    
    $ipAddressesToScan = Convert-IPRangeToAddresses -RangeString $Range
    if ($ipAddressesToScan.Count -eq 0) {
        Write-JsonOutput -Success $false -Message "No valid IP addresses to scan from range: $Range"
        return
    }

    Write-Host "Scanning $($ipAddressesToScan.Count) IP addresses..."

    foreach ($ip in $ipAddressesToScan) {
        Write-Host "Testing WinRM on $ip..."
        try {
            $testWsManParams = @{
                ComputerName = $ip
                ErrorAction = 'Stop' # Stop on error to catch it
                TimeoutSec = 5 # Shorter timeout for quicker scan
            }
            if ($Cred) { $testWsManParams.Credential = $Cred }

            Test-WSMan @testWsManParams
            
            # If Test-WSMan succeeds, it doesn't output anything but also doesn't throw an error.
            Write-Host "WinRM responsive on $ip"
            $availableServers.Add($ip)
        }
        catch {
            # Test-WSMan failed for this IP
            Write-Host "WinRM not responsive or error on $ip`: $($_.Exception.Message.Split([Environment]::NewLine)[0])"
        }
    }

    if ($availableServers.Count -gt 0) {
        Write-JsonOutput -Success $true -Message "Network scan completed. Found $($availableServers.Count) server(s) with WinRM enabled." -Data @{ availableServers = $availableServers }
    } else {
        Write-JsonOutput -Success $true -Message "Network scan completed. No servers with WinRM enabled were found in the specified range." -Data @{ availableServers = @() }
    }
}


# --- Action: Reboot Server ---
function Invoke-ServerReboot {
    param ([string]$ServerName, [System.Management.Automation.PSCredential]$Cred)
    Write-Host "Attempting to reboot server: $ServerName"
    try {
        $rebootParams = @{
            ComputerName = $ServerName
            Force = $true
            ErrorAction = 'Stop'
        }
        if ($Cred) { $rebootParams.Credential = $Cred }
        Restart-Computer @rebootParams
        Write-JsonOutput -Success $true -Message "Reboot command issued successfully to $ServerName." -Status "Rebooting"
    }
    catch {
        Write-JsonOutput -Success $false -Message "Error rebooting $ServerName`: $($_.Exception.Message)"
    }
}

# --- Action: Trigger Windows Updates ---
function Invoke-ServerWindowsUpdate {
    param ([string]$ServerName, [System.Management.Automation.PSCredential]$Cred)
    Write-Host "Attempting to trigger Windows Updates on server: $ServerName using USOClient"
    try {
        $usoCommand = "UsoClient.exe StartScan" 
        $scriptBlock = [scriptblock]::Create($usoCommand)
        $invokeParams = @{
            ComputerName = $ServerName
            ScriptBlock = $scriptBlock
            ErrorAction = 'Stop'
        }
        if ($Cred) { $invokeParams.Credential = $Cred }
        Invoke-Command @invokeParams
        Write-JsonOutput -Success $true -Message "Windows Update command ('$usoCommand') issued to $ServerName via USOClient. Check server logs for details." -Status "Updating"
    }
    catch {
        Write-JsonOutput -Success $false -Message "Error triggering updates on $ServerName (USOClient): $($_.Exception.Message)"
    }
}

# --- Action: Get Server Status ---
function Get-ServerDetailedStatus {
    param ([string]$ServerName, [System.Management.Automation.PSCredential]$Cred)
    Write-Host "Attempting to get status for server: $ServerName"
    try {
        # First, check basic WinRM connectivity as Test-Connection (ping) can be misleading
        $testWsManParamsStatus = @{ ComputerName = $ServerName; ErrorAction = 'SilentlyContinue'; TimeoutSec = 10 }
        if ($Cred) { $testWsManParamsStatus.Credential = $Cred }
        
        if (-not (Test-WSMan @testWsManParamsStatus)) {
            Write-JsonOutput -Success $true -Message "$ServerName is Offline or WinRM is not accessible." -Status "Offline"
            return
        }

        # If WinRM is accessible, proceed to get details
        $invokeParams = @{
            ComputerName = $ServerName
            ErrorAction = 'Stop'
            ScriptBlock = {
                $osInfo = Get-CimInstance Win32_OperatingSystem
                $pendingReboot = (Get-ItemProperty "HKLM:SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired" -ErrorAction SilentlyContinue) -ne $null
                return @{
                    LastBootUpTime = $osInfo.LastBootUpTime
                    IsRebootPending = $pendingReboot
                    OSVersion = $osInfo.Caption
                }
            }
        }
        if ($Cred) { $invokeParams.Credential = $Cred }
        
        $remoteDetails = Invoke-Command @invokeParams
        
        $currentStatus = "Online"
        $message = "$ServerName is Online. OS: $($remoteDetails.OSVersion). Last boot: $($remoteDetails.LastBootUpTime)."

        if ($remoteDetails.IsRebootPending) {
            $currentStatus = "Needs Reboot"
            $message += " A reboot is pending."
        }
        Write-JsonOutput -Success $true -Message $message -Status $currentStatus
    }
    catch {
        Write-JsonOutput -Success $false -Message "Error getting status for $ServerName`: $($_.Exception.Message)" -Status "Error"
    }
}


# --- Main Script Logic ---
switch ($Action) {
    "Reboot" {
        if (-not $TargetServer) { Write-JsonOutput -Success $false -Message "TargetServer is required for Reboot action."; return }
        Invoke-ServerReboot -ServerName $TargetServer -Cred $Credential
    }
    "Update" {
        if (-not $TargetServer) { Write-JsonOutput -Success $false -Message "TargetServer is required for Update action."; return }
        Invoke-ServerWindowsUpdate -ServerName $TargetServer -Cred $Credential
    }
    "Status" {
        if (-not $TargetServer) { Write-JsonOutput -Success $false -Message "TargetServer is required for Status action."; return }
        Get-ServerDetailedStatus -ServerName $TargetServer -Cred $Credential
    }
    "ScanNetwork" {
        if (-not $IPRange) { Write-JsonOutput -Success $false -Message "IPRange is required for ScanNetwork action (e.g., '192.168.1.1-192.168.1.10' or '192.168.1.0/24')."; return }
        Discover-WinRmServers -Range $IPRange -Cred $Credential
    }
    default {
        Write-JsonOutput -Success $false -Message "Invalid action specified: $Action. Allowed actions are Reboot, Update, Status, ScanNetwork."
    }
}
