param([Parameter(Mandatory)][string]$Hail)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
$PSNativeCommandArgumentPassing = 'Standard'
$step = 'environment'

function Run($program, [string[]]$arguments) {
    $lines = @(& $program @arguments)
    $code = $LASTEXITCODE
    $lines | ForEach-Object { Write-Host $_ }
    if ($code -ne 0) { throw "$program $arguments exited $code" }
    return $lines -join "`n"
}

# Give cmd its command string verbatim, including quotes around paths.
function Redirected([string]$command, [switch]$ExpectFailure) {
    $info = [Diagnostics.ProcessStartInfo]::new()
    $info.FileName = "$env:SystemRoot\System32\cmd.exe"
    $info.WorkingDirectory = $root
    $info.Arguments = '/d /s /c "' + $command + '"'
    $info.UseShellExecute = $false
    $info.RedirectStandardOutput = $true
    $process = [Diagnostics.Process]::Start($info)
    try {
        $output = $process.StandardOutput.ReadToEnd()
        Write-Host -NoNewline $output
        $process.WaitForExit()
        if (($process.ExitCode -ne 0) -ne $ExpectFailure.IsPresent) {
            throw "$command returned $($process.ExitCode)"
        }
        return $output.Replace("`r`n","`n").TrimEnd("`n")
    } finally { $process.Dispose() }
}

function Field($text, $pattern) {
    if ($text -cmatch "(?m)$pattern") { return $Matches[1] }
    throw "Missing or unexpected output for $pattern"
}

try {
    $root = Join-Path $env:RUNNER_TEMP ([guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $root | Out-Null
    Set-Location -LiteralPath $root
    $env:GIT_CONFIG_GLOBAL = "$root\gitconfig"
    Run git @('config','--global','user.name','W1 Test')
    Run git @('config','--global','user.email','w1@example.invalid')
    Run git @('config','--global','core.autocrlf','true')
    Run git @('config','--show-origin','--get-all','core.autocrlf')

    $sshDir = "$env:SystemRoot\System32\OpenSSH"
    $env:Path = "$sshDir;$env:Path"
    foreach ($tool in 'ssh-keygen.exe','ssh.exe') {
        $source = (Get-Command $tool -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source
        Write-Host "$tool $source"
        if ($source -ne "$sshDir\$tool") { throw "W-1: Windows' own OpenSSH client is not on this image" }
    }
    Run ssh.exe @('-V')

    # 1. Generate the first key through hail.
    $step = '1 key new'
    $created = Run $Hail @('key','new','--name','w1','--algorithm','ssh-ed25519','--no-passphrase')
    if ($created -cnotmatch '(?m)^ssh-ed25519 AAAA\S+') { throw 'Missing public key' }

    # 2. Generate, recover without prompting, import and list the second key.
    $step = '2 key import'
    Run ssh-keygen.exe @('-t','ed25519','-N','','-f','k2','-C','w2')
    $public = ((Get-Content -Raw k2.pub) -split '\s+')[0..1] -join ' '
    $derived = Redirected 'ssh-keygen.exe -y -f k2 < NUL'
    if ($public -cnotmatch '^ssh-ed25519 AAAA\S+$' -or
        (($derived -split '\s+')[0..1] -join ' ') -cne $public) { throw 'Public key mismatch' }
    Run $Hail @('key','add','--name','w2','--private','k2')
    $list = Run $Hail @('key','list')
    foreach ($name in 'w1','w2') {
        if ($list -cnotmatch "(?m)\b$name\b.*\bsigning[ \t]+ssh-ed25519[ \t]+active\b") { throw "Missing active $name" }
    }

    # 3. Initialize with w2 as root and inspect the raw attributes.
    $step = '3 init'
    $rec = "$root\rec"
    $init = Run $Hail @('init',$rec,'--kind','personal','--name','w1-check','--person','tester',
                        '--identity','w1@example.invalid','--key','w2')
    $record = Field $init '^record-id: ([a-f0-9]{64})$'
    $governance = Field $init '^path: (events/governance/.+)$'
    if ($init -cnotmatch '(?m)^branch: main$') { throw 'Expected main' }
    $attrs = [IO.File]::ReadAllBytes("$rec\.gitattributes")
    if (![Linq.Enumerable]::SequenceEqual[byte]($attrs, [Text.Encoding]::ASCII.GetBytes("* -text`n"))) {
        throw 'Missing autocrlf guard or incorrect bytes'
    }

    # 4. Clone through a bare remote.
    $step = '4 clone'
    $remote = "$root\remote.git"
    $c1 = "$root\c1"
    $c2 = "$root\c2"
    Run git @('clone','--bare',$rec,$remote)
    Run git @('clone',$remote,$c1)

    # 5. Send the NOTE with exactly one LF.
    $step = '5 send'
    [IO.File]::WriteAllText("$root\body", "W-1: a signed hail from a fresh clone.`n")
    $sent = Redirected ('"{0}" send --repo "{1}" --from person.tester --to person.tester --marker NOTE --stdin --key w2 < body' -f $Hail,$c1)
    $id = Field $sent '^id: (\S+)$'
    $path = Field $sent '^path: (\S+)$'
    $commit = Field $sent '^commit: (\S+)$'

    # 6. Replay a fresh clone and bind its governance id to init.
    $step = '6 replay'
    Run git @('clone',$remote,$c2)
    if ((Run git @('-C',$c2,'config','--get','core.autocrlf')) -ne 'true') { throw 'Expected autocrlf=true' }
    $replay = Run $Hail @('replay','--repo',$c2)
    $govId = Field $replay "\Aread: record $record at (\S+): 2 hails, 2 stand, 0 void, 0 not judged\z"
    $govPattern = '(?<![a-zA-Z0-9])' + [regex]::Escape($govId) + '(?![a-zA-Z0-9])'
    if ($governance -cnotmatch $govPattern -and $init -cnotmatch "(?m)^id: $([regex]::Escape($govId))$") {
        throw 'Governance id differs from init'
    }

    # 7. Require the exact NOTE, signer and key in JSON.
    $step = '7 replay JSON'
    $json = Run $Hail @('replay','--json','--repo',$c2) | ConvertFrom-Json
    $notes = @($json.hails | Where-Object id -CEQ $id)
    $note = $notes[0]
    if ($notes.Count -ne 1 -or $note.result -cne 'stands' -or $note.cover -cne 'signed' -or
        $note.signer -cne 'person.tester' -or @($note.keys).Count -ne 1 -or @($note.keys)[0] -cne $public) {
        throw 'Unexpected NOTE or signature'
    }

    # 8. Compare all working files to raw blobs. Native redirection preserves bytes in PowerShell 7.4+.
    $step = '8 working tree'
    if ($PSVersionTable.PSVersion -lt [version]'7.4') { throw 'Need byte-preserving native redirection' }
    foreach ($file in Get-ChildItem -LiteralPath $c2 -Recurse -File -Force) {
        $relative = [IO.Path]::GetRelativePath($c2, $file.FullName).Replace('\','/')
        if ($relative -like '.git/*') { continue }
        Write-Host "Checking $relative"
        git -C $c2 cat-file blob "HEAD:$relative" > "$root\blob"
        if ($LASTEXITCODE -ne 0) { throw "Cannot read $relative" }
        $bytes = [IO.File]::ReadAllBytes($file.FullName)
        $blob = [IO.File]::ReadAllBytes("$root\blob")
        Write-Host ([Text.Encoding]::UTF8.GetString($blob))
        if ($bytes -contains 13 -or ![Linq.Enumerable]::SequenceEqual[byte]($bytes,$blob)) {
            throw "CR or changed bytes in $relative"
        }
    }

    # 9. Use a one-byte encoding for offsets only. Feed original bytes through cmd redirection.
    $step = '9 Windows signature'
    $bytes = [IO.File]::ReadAllBytes("$c2\$path")
    $view = [Text.Encoding]::Latin1.GetString($bytes)
    $offset = $view.IndexOf('-----BEGIN SSH SIGNATURE-----',[StringComparison]::Ordinal)
    if ($offset -le 0 -or !$view.Substring(0,$offset).EndsWith("end hail/2-draft`n",[StringComparison]::Ordinal)) {
        throw 'Missing signature or incorrect message ending'
    }
    [byte[]]$message = $bytes[0..($offset-1)]
    [IO.File]::WriteAllBytes("$root\message",$message)
    [IO.File]::WriteAllBytes("$root\signature",$bytes[$offset..($bytes.Length-1)])
    [IO.File]::WriteAllText("$root\allowed","person.tester $public`n")
    $verify = 'ssh-keygen.exe -Y verify -n hail -f allowed -I person.tester -s signature < message'
    $good = Redirected $verify
    if ($good -cnotmatch '^Good "hail" signature for person\.tester with ED25519 key SHA256:\S+') {
        throw 'Missing verification receipt'
    }
    $message[0] = $message[0] -bxor 1
    [IO.File]::WriteAllBytes("$root\message",$message)
    Redirected $verify -ExpectFailure
    Write-Host 'Changed message rejected'

    # 10.1. Make the first clone's remote unreachable.
    $step = '10 offline send'
    Run git @('-C',$c1,'remote','set-url','origin','http://127.0.0.1:9/remote.git')

    # 10.2. Expect exactly exit 3. Inherit stderr so only stdout enters the checks.
    $send = [Diagnostics.ProcessStartInfo]::new($Hail)
    $send.UseShellExecute = $false
    $send.RedirectStandardInput = $true
    $send.StandardInputEncoding = [Text.UTF8Encoding]::new($false)
    $send.RedirectStandardOutput = $true
    foreach ($arg in 'send','--repo',$c1,'--from','person.tester','--to','person.tester','--marker','NOTE','--stdin','--key','w2') {
        $send.ArgumentList.Add($arg)
    }
    $process = [Diagnostics.Process]::Start($send)
    try {
        $process.StandardInput.Write("W-1: a hail held while offline, then synced.`n")
        $process.StandardInput.Close()
        $receipt = $process.StandardOutput.ReadToEnd().Replace("`r`n","`n")
        Write-Host -NoNewline $receipt
        $process.WaitForExit()
        if ($process.ExitCode -ne 3) { throw "Offline send exited $($process.ExitCode)" }
    } finally { $process.Dispose() }
    $heldId = Field $receipt '^held: (\S+)$'
    if ($heldId -ceq $id -or (Field $receipt '^id: (\S+)$') -cne $heldId -or
        $receipt -cnotmatch '(?m)^path: \S+$' -or $receipt -cnotmatch '(?m)^push: network$') {
        throw 'Unexpected offline receipt'
    }

    # 10.3. Exactly one NOTE awaits a push.
    $held = @(& $Hail held --repo $c1)
    $held | Write-Host
    if ($LASTEXITCODE -ne 0 -or $held.Count -ne 1 -or $held[0] -cne "$heldId NOTE re: none will push") {
        throw 'Unexpected held list before sync'
    }

    # 10.4. Restore the bare remote and sync.
    $step = '10 sync'
    Run git @('-C',$c1,'remote','set-url','origin',$remote)
    Run $Hail @('sync','--repo',$c1)

    # 10.5. Nothing remains held and the remote received this HEAD.
    $held = @(& $Hail held --repo $c1)
    if ($LASTEXITCODE -ne 0 -or $held.Count -ne 0) { throw 'Expected no held hails after sync' }
    $main = Run git @('-C',$remote,'rev-parse','main')
    if ($main -cne (Run git @('-C',$c1,'rev-parse','HEAD'))) { throw 'Remote differs after sync' }

    # 10.6. Replay all three hails from the remote in a fresh clone.
    $step = '10 replay'
    $c3 = "$root\c3"
    Run git @('clone',$remote,$c3)
    $replay = Run $Hail @('replay','--repo',$c3)
    if ($replay -cne "read: record $record at ${govId}: 3 hails, 3 stand, 0 void, 0 not judged") {
        throw 'Unexpected replay after sync'
    }

    # 10.7. Bind both NOTE ids to the signer and the public key from step 2.
    $json = Run $Hail @('replay','--json','--repo',$c3) | ConvertFrom-Json
    foreach ($noteId in $id, $heldId) {
        $notes = @($json.hails | Where-Object id -CEQ $noteId)
        if ($notes.Count -ne 1) { throw "Expected one entry for $noteId" }
        $note = $notes[0]
        if ($note.result -cne 'stands' -or $note.cover -cne 'signed' -or $note.signer -cne 'person.tester' -or
            @($note.keys).Count -ne 1 -or @($note.keys)[0] -cne $public) {
            throw "Unexpected signature or result for $noteId"
        }
    }

    # 4.1 (12). Check the effective setting in a fresh clone.
    $step = '12 clean'
    $c4 = "$root\c4"
    Run git @('clone',$remote,$c4)
    if ((Run git @('-C',$c4,'config','--get','core.autocrlf')) -cne 'true') { throw 'Expected autocrlf=true' }

    # 4.2. Parse one JSON value and require the exact property types.
    $next = @(& $Hail next --seat person.tester --all --json --repo $c4)
    $code = $LASTEXITCODE
    $next | Write-Host
    if ($code -notin 0,1) { throw "next exited $code" }
    $doc = [System.Text.Json.JsonDocument]::Parse(($next -join "`n"), [System.Text.Json.JsonDocumentOptions]::new())
    try {
        $obj = $doc.RootElement
        $stops = $obj.GetProperty('active-stops')
        if ($obj.GetProperty('record-id').GetString() -cne $record -or
            $stops.ValueKind -ne [System.Text.Json.JsonValueKind]::Array -or $stops.GetArrayLength() -ne 0 -or
            $obj.GetProperty('clean').ValueKind -ne [System.Text.Json.JsonValueKind]::True) {
            throw 'Unexpected record, active stops or clean flag'
        }
    } finally { $doc.Dispose() }

    # 4.3. Check tracked files independently of next.
    $status = @(git -C $c4 status --porcelain --untracked-files=no)
    if ($LASTEXITCODE -ne 0 -or $status.Count -ne 0) { throw "Unexpected git status: $status" }
    # 4.4. Report only after both checks.
    Write-Host 'W-1 step 12: clean true under core.autocrlf=true'

    # 5.1-5.3 (13). Start a new Windows PowerShell for each send.
    $step = '13 Windows PowerShell bodies'
    $child = "$root\send.ps1"
    [IO.File]::WriteAllText($child, @'
param($Hail, $c1, $method)
$ErrorActionPreference = 'Stop'
Write-Output $PSVersionTable.PSVersion.ToString()
Write-Output $OutputEncoding.WebName
if ($PSVersionTable.PSVersion.Major -ne 5) { throw 'Expected Windows PowerShell 5' }
$ErrorActionPreference = 'Continue'
$send = @('send','--repo',$c1,'--from','person.tester','--to','person.tester','--marker','NOTE','--key','w2')
$text = "W-1: caf$([char]0x00E9) by $method."
if ($method -ceq 'file') {
    $body = "$PSScriptRoot\e-file"
    $text | Out-File -Encoding utf8 -FilePath $body
    & $Hail @send --body-file $body 2>&1 | ForEach-Object { if ($_ -is [Management.Automation.ErrorRecord]) { [Console]::Error.WriteLine($_.ToString()) } else { $_ } }
} else {
    if ($method -ceq 'a UTF-8 pipe') { $OutputEncoding = [Text.UTF8Encoding]::new($false) }
    $text | & $Hail @send --stdin 2>&1 | ForEach-Object { if ($_ -is [Management.Automation.ErrorRecord]) { [Console]::Error.WriteLine($_.ToString()) } else { $_ } }
}
exit $LASTEXITCODE
'@, [Text.Encoding]::ASCII)

    function SendBody($method) {
        $info = [Diagnostics.ProcessStartInfo]::new('powershell.exe')
        $info.WorkingDirectory = $root
        $info.UseShellExecute = $false
        $info.RedirectStandardOutput = $true
        $info.RedirectStandardError = $true
        foreach ($arg in '-NoProfile','-NonInteractive','-File',$child,$Hail,$c1,$method) {
            $info.ArgumentList.Add($arg)
        }
        $process = [Diagnostics.Process]::Start($info)
        $errors = [IO.MemoryStream]::new()
        try {
            $copy = $process.StandardError.BaseStream.CopyToAsync($errors)
            $stdout = $process.StandardOutput.ReadToEnd().Replace("`r`n","`n")
            $process.WaitForExit()
            $copy.GetAwaiter().GetResult() | Out-Null
            $code = $process.ExitCode
            $raw = $errors.ToArray()
        } finally {
            $errors.Dispose()
            $process.Dispose()
        }
        $stderr = [Text.Encoding]::UTF8.GetString($raw).TrimEnd("`r","`n")
        Write-Host "By $method, exit $code"
        Write-Host $stdout
        Write-Host "stderr: $stderr"
        Write-Host "stderr hex: $([Convert]::ToHexString($raw))"
        $version, $encoding, $receipt = $stdout -split "`n",3
        if (([version]$version).Major -ne 5 -or !$encoding) { throw 'Missing Windows PowerShell 5 details' }
        $line = "refused (exit $code): " + (($stderr + ' ' + $receipt).Trim() -replace '[\r\n]+',' ')
        if ($code -eq 0) {
            $filed = Field $receipt '^path: (\S+)$'
            $bytes = [IO.File]::ReadAllBytes((Join-Path $c1 $filed))
            $text = [Text.UTF8Encoding]::new($false,$true).GetString($bytes)
            $line = Field $text '^(W-1: [^\n]*)$'
            Write-Host "filed: $line"
            Write-Host "filed hex: $([Convert]::ToHexString([Text.Encoding]::UTF8.GetBytes($line)))"
            if ($method -cne 'the default pipe') {
                $expected = "W-1: caf$([char]0x00E9) by $method."
                if (!$line.Equals($expected, [StringComparison]::Ordinal) -or
                    $text.Contains([char]0xFEFF) -or $bytes -contains 13) {
                    throw "Wrong UTF-8 body, BOM or CR by $method"
                }
            }
        }
        return [pscustomobject]@{ Code=$code; ErrorText=$stderr; Line=$line; Version=$version; Encoding=$encoding }
    }

    # 5.1. Require both normalizations and the filed UTF-8 line.
    $byFile = SendBody 'file'
    if ($byFile.Code -ne 0 -or $byFile.ErrorText -cne 'hail: body: dropped a UTF-8 BOM; read CRLF as LF') {
        throw 'Unexpected file result'
    }

    # 5.2. Record the default pipe without prescribing the character that arrives.
    $defaultPipe = SendBody 'the default pipe'
    if ($defaultPipe.Code -notin 0,2) { throw 'Unexpected default pipe exit' }

    # 5.3. Permit the CRLF notice on a UTF-8 pipe.
    $utf8Pipe = SendBody 'a UTF-8 pipe'
    if ($utf8Pipe.Code -ne 0 -or ($utf8Pipe.ErrorText -and $utf8Pipe.ErrorText -cnotmatch '^hail: body: .*CRLF.*$')) {
        throw 'Unexpected UTF-8 pipe result'
    }

    # 5.4. Replay the three original hails and each successful send.
    $c5 = "$root\c5"
    Run git @('clone',$remote,$c5)
    $count = 3 + 2 + [int]($defaultPipe.Code -eq 0)
    $replay = Run $Hail @('replay','--repo',$c5)
    if ($replay -cne "read: record $record at ${govId}: $count hails, $count stand, 0 void, 0 not judged") {
        throw 'Unexpected replay after Windows PowerShell sends'
    }

    # 5.5. Report the default encoding observed in the default pipe process.
    Write-Host ("W-1 finding: Windows PowerShell $($defaultPipe.Version), `$OutputEncoding $($defaultPipe.Encoding): " +
                "by file $($byFile.Line); by the default pipe $($defaultPipe.Line); by a UTF-8 pipe $($utf8Pipe.Line)")
    exit 0
} catch {
    throw "W-1 step $step failed: $($_.Exception.Message)"
}
