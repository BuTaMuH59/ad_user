#Requires -RunAsAdministrator
# Автор: Алексей Новиков
<#
.SYNOPSIS
    Графическая утилита для обслуживания пользователей Active Directory.
    Запускается на Windows 11 (клиент) с установленным RSAT: AD PowerShell module.
    Сервер каталогов: Windows Server 2022 Standard.

.DESCRIPTION
    Кнопки:
      1. Добавить пользователя в AD в указанную OU
      2. Заблокировать (отключить) пользователя и переместить в указанную OU
      3. Разблокировать (включить) пользователя
      4. Удалить пользователя
      5. Скопировать права (членство в группах) от одного пользователя другому

    Требования:
      - Установленный RSAT: Active Directory module
        (Add-WindowsCapability -Name Rsat.ActiveDirectory.DS-LDS.Tools~~~~0.0.1.0 -Online)
      - Права на выполнение операций (обычно запуск от администратора домена / оператора учёта)
      - Сетевой доступ к контроллеру домена

.NOTES
    Файл: C:\Users\sysadm\Desktop\Projects\ad_user\ad_user_gui.ps1
    Кодировка: UTF-8 with BOM (обязательно для корректного чтения русским PowerShell 5.1)
#>

#region Проверка модуля ActiveDirectory
if (-not (Get-Module -ListAvailable -Name ActiveDirectory)) {
    $msg = @"
Модуль ActiveDirectory не найден на этой машине.

Установите RSAT (от администратора PowerShell):
    Add-WindowsCapability -Name Rsat.ActiveDirectory.DS-LDS.Tools~~~~0.0.1.0 -Online

После установки перезапустите скрипт.
"@
    Add-Type -AssemblyName System.Windows.Forms
    [System.Windows.Forms.MessageBox]::Show($msg, 'AD User GUI', 'OK', 'Error') | Out-Null
    exit 1
}
Import-Module ActiveDirectory -Force -ErrorAction Stop
#endregion

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Web

[System.Windows.Forms.Application]::EnableVisualStyles()

#region Вспомогательные функции
function Write-Log {
    param([string]$Text)
    $ts = Get-Date -Format 'HH:mm:ss'
    $script:logBox.AppendText("[$ts] $Text`r`n")
    $script:logBox.ScrollToCaret()
}

function Get-CurrentDomainDN {
    try { return (Get-ADDomain).DistinguishedName }
    catch { return 'DC=domain,DC=local' }
}

function Resolve-OU {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $null }
    $p = $Path.Trim()
    if ($p -notmatch '^OU=|^CN=') { $p = "OU=$p" }
    if ($p -notmatch ',DC=') { $p = "$p,$(Get-CurrentDomainDN)" }
    return $p
}

function Find-User {
    param([string]$Identity)
    if ([string]::IsNullOrWhiteSpace($Identity)) { return $null }
    $term = $Identity.Trim()
    # Если введено точное имя учётки (sAMAccountName) — ищем напрямую
    if ($term -match '^[a-zA-Z0-9._-]+$') {
        try { return Get-ADUser -Identity $term -Properties MemberOf, Enabled -ErrorAction Stop }
        catch { return $null }
    }
    # Иначе ищем по части имени/фамилии (DisplayName, GivenName, Surname)
    try {
        $results = Get-ADUser -Filter "(DisplayName -like '*$term*') -or (GivenName -like '*$term*') -or (Surname -like '*$term*')" -Properties MemberOf, Enabled -ErrorAction Stop
        return $results
    } catch {
        return $null
    }
}
#endregion

$form = New-Object System.Windows.Forms.Form
$form.Text = 'AD User Manager  (Server: Windows Server 2022 Std)'
$form.Size = New-Object System.Drawing.Size(980, 760)
$form.StartPosition = 'CenterScreen'
$form.MaximumSize = New-Object System.Drawing.Size(980, 760)

#region Общие поля (учётная запись)
$grpId = New-Object System.Windows.Forms.GroupBox
$grpId.Text = '1. Целевой пользователь (для кнопок 2-6) / исходный для копирования прав'
$grpId.Location = New-Object System.Drawing.Point(12, 12)
$grpId.Size = New-Object System.Drawing.Size(940, 150)

$lblSam = New-Object System.Windows.Forms.Label
$lblSam.Text = 'Логин (sAMAccountName) или часть имени/фамилии для поиска:'
$lblSam.Location = New-Object System.Drawing.Point(16, 30)
$lblSam.Size = New-Object System.Drawing.Size(220, 24)
$txtSam = New-Object System.Windows.Forms.TextBox
$txtSam.Location = New-Object System.Drawing.Point(240, 28)
$txtSam.Size = New-Object System.Drawing.Size(220, 24)

$btnSearch = New-Object System.Windows.Forms.Button
$btnSearch.Text = "🔍"
$btnSearch.Location = New-Object System.Drawing.Point(465, 26)
$btnSearch.Size = New-Object System.Drawing.Size(30, 30)
$btnSearch.Font = New-Object System.Drawing.Font('Segoe UI Symbol', 10)
$btnSearch.BackColor = [System.Drawing.Color]::FromArgb(230, 240, 255)
$btnSearch.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnSearch.FlatAppearance.BorderSize = 0
$btnSearch.Cursor = [System.Windows.Forms.Cursors]::Hand
$btnSearch.Add_Click({
    $term = $txtSam.Text.Trim()
    if ([string]::IsNullOrWhiteSpace($term)) {
        Write-Log "Введите часть имени или логина для поиска."
        return
    }
    $results = Find-User $term
    if (-not $results) {
        Write-Log "Пользователи по запросу '$term' не найдены."
        return
    }
    if ($results -is [System.Array] -and $results.Count -gt 1) {
        # Открываем окно выбора
        $selectForm = New-Object System.Windows.Forms.Form
        $selectForm.Text = "Выбор пользователя (найдено: $($results.Count))"
        $selectForm.Size = New-Object System.Drawing.Size(500, 400)
        $selectForm.StartPosition = 'CenterParent'
        $selectForm.MinimumSize = New-Object System.Drawing.Size(400, 300)

        $listBox = New-Object System.Windows.Forms.ListBox
        $listBox.Dock = [System.Windows.Forms.DockStyle]::Fill
        $listBox.SelectionMode = [System.Windows.Forms.SelectionMode]::One
        foreach ($u in $results) {
            $listBox.Items.Add("$($u.SamAccountName) — $($u.Name)")
        }
        $selectForm.Controls.Add($listBox)

        $btnOk = New-Object System.Windows.Forms.Button
        $btnOk.Text = "Выбрать"
        $btnOk.Dock = [System.Windows.Forms.DockStyle]::Bottom
        $btnOk.Height = 35
        $btnOk.DialogResult = [System.Windows.Forms.DialogResult]::OK
        $selectForm.Controls.Add($btnOk)

        if ($selectForm.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
            $selected = $listBox.SelectedItem
            if ($selected) {
                $sam = $selected.Split(' — ')[0]
                $txtSam.Text = $sam
                Write-Log "Выбран пользователь: $sam"
            }
        }
        $selectForm.Dispose()
    } elseif ($results -isnot [System.Array]) {
        # Один результат — подставляем логин
        $txtSam.Text = $results.SamAccountName
        Write-Log "Найден пользователь: $($results.SamAccountName)"
    }
})

$lblOuTarget = New-Object System.Windows.Forms.Label
$lblOuTarget.Text = 'OU (для создания / перемещения):'
$lblOuTarget.Location = New-Object System.Drawing.Point(16, 62)
$lblOuTarget.Size = New-Object System.Drawing.Size(220, 24)

$btnOuSelect = New-Object System.Windows.Forms.Button
$btnOuSelect.Text = "📂"
$btnOuSelect.Location = New-Object System.Drawing.Point(465, 60)
$btnOuSelect.Size = New-Object System.Drawing.Size(30, 30)
$btnOuSelect.Font = New-Object System.Drawing.Font('Segoe UI Symbol', 12)
$btnOuSelect.BackColor = [System.Drawing.Color]::FromArgb(230, 240, 255)
$btnOuSelect.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnOuSelect.Cursor = [System.Windows.Forms.Cursors]::Hand
$btnOuSelect.Add_Click({
    try {
        $ous = Get-ADOrganizationalUnit -Filter * -Properties DistinguishedName | Sort-Object Name
        if (-not $ous) {
            Write-Log "Организационные подразделения не найдены."
            return
        }
        
        $selectForm = New-Object System.Windows.Forms.Form
        $selectForm.Text = "Выбор OU"
        $selectForm.Size = New-Object System.Drawing.Size(500, 450)
        $selectForm.StartPosition = 'CenterParent'

        $listBox = New-Object System.Windows.Forms.ListBox
        $listBox.Dock = [System.Windows.Forms.DockStyle]::Fill
        $listBox.SelectionMode = [System.Windows.Forms.SelectionMode]::One
        foreach ($ou in $ous) {
            # Отображаем читаемое имя, храним полный DN
            $listBox.Items.Add("$($ou.Name) — $($ou.DistinguishedName)")
        }
        $selectForm.Controls.Add($listBox)

        $btnOk = New-Object System.Windows.Forms.Button
        $btnOk.Text = "Выбрать"
        $btnOk.Dock = [System.Windows.Forms.DockStyle]::Bottom
        $btnOk.Height = 35
        $btnOk.DialogResult = [System.Windows.Forms.DialogResult]::OK
        $selectForm.Controls.Add($btnOk)

        if ($selectForm.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
            $selectedItem = $listBox.SelectedItem
            if ($selectedItem) {
                # Разделяем строку по разделителю " — "
                $parts = $selectedItem -split ' — ', 2
                if ($parts.Count -eq 2) {
                    $txtOuTarget.Text = $parts[1].Trim()
                    Write-Log "Выбрана OU: $($parts[1])"
                } else {
                    Write-Log "Ошибка разбора выбранной OU."
                }
            }
        }
        $selectForm.Dispose()
    } catch {
        Write-Log "Ошибка получения списка OU: $($_.Exception.Message)"
    }
})

$txtOuTarget = New-Object System.Windows.Forms.TextBox
$txtOuTarget.Location = New-Object System.Drawing.Point(240, 60)
$txtOuTarget.Size = New-Object System.Drawing.Size(220, 24)
$txtOuTarget.Text = "OU=Users,$(Get-CurrentDomainDN)"

# Добавляем все элементы блока в группу
$grpId.Controls.AddRange(@($lblSam, $txtSam, $btnSearch, $lblOuTarget, $txtOuTarget, $btnOuSelect, $lblNewPwd, $txtNewPwd, $chkPwdDefault))

$txtOuTarget = New-Object System.Windows.Forms.TextBox
$txtOuTarget.Location = New-Object System.Drawing.Point(240, 60)
$txtOuTarget.Size = New-Object System.Drawing.Size(220, 24)
$txtOuTarget.Text = "OU=Users,$(Get-CurrentDomainDN)"

$lblNewPwd = New-Object System.Windows.Forms.Label
$lblNewPwd.Text = 'Пароль (при создании / смене):'
$lblNewPwd.Location = New-Object System.Drawing.Point(520, 30)
$lblNewPwd.Size = New-Object System.Drawing.Size(170, 24)
$txtNewPwd = New-Object System.Windows.Forms.TextBox
$txtNewPwd.Location = New-Object System.Drawing.Point(700, 28)
$txtNewPwd.Size = New-Object System.Drawing.Size(220, 24)
$txtNewPwd.UseSystemPasswordChar = $true

$chkPwdDefault = New-Object System.Windows.Forms.CheckBox
$chkPwdDefault.Text = 'Случайный пароль (вывести в лог)'
$chkPwdDefault.Location = New-Object System.Drawing.Point(520, 62)
$chkPwdDefault.Size = New-Object System.Drawing.Size(290, 24)
$chkPwdDefault.Checked = $true

$grpId.Controls.AddRange(@($lblSam, $txtSam, $btnSearch, $lblOuTarget, $txtOuTarget, $btnOuSelect, $lblNewPwd, $txtNewPwd, $chkPwdDefault))
$form.Controls.Add($grpId)
#endregion

#region Кнопка 1: создать пользователя
$grpCreate = New-Object System.Windows.Forms.GroupBox
$grpCreate.Text = '2. Данные нового пользователя (кнопка 1)'
$grpCreate.Location = New-Object System.Drawing.Point(12, 150)
$grpCreate.Size = New-Object System.Drawing.Size(940, 120)

$lblFirst = New-Object System.Windows.Forms.Label
$lblFirst.Text = 'Имя (First name):'
$lblFirst.Location = New-Object System.Drawing.Point(16, 30)
$lblFirst.Size = New-Object System.Drawing.Size(150, 24)
$txtFirst = New-Object System.Windows.Forms.TextBox
$txtFirst.Location = New-Object System.Drawing.Point(170, 28)
$txtFirst.Size = New-Object System.Drawing.Size(220, 24)

$lblLast = New-Object System.Windows.Forms.Label
$lblLast.Text = 'Фамилия (Last name):'
$lblLast.Location = New-Object System.Drawing.Point(410, 30)
$lblLast.Size = New-Object System.Drawing.Size(150, 24)
$txtLast = New-Object System.Windows.Forms.TextBox
$txtLast.Location = New-Object System.Drawing.Point(565, 28)
$txtLast.Size = New-Object System.Drawing.Size(220, 24)

$lblDisplay = New-Object System.Windows.Forms.Label
$lblDisplay.Text = 'Отображаемое имя:'
$lblDisplay.Location = New-Object System.Drawing.Point(16, 62)
$lblDisplay.Size = New-Object System.Drawing.Size(150, 24)
$txtDisplay = New-Object System.Windows.Forms.TextBox
$txtDisplay.Location = New-Object System.Drawing.Point(170, 60)
$txtDisplay.Size = New-Object System.Drawing.Size(615, 24)

$btnCreate = New-Object System.Windows.Forms.Button
$btnCreate.Text = '1. Добавить пользователя в AD'
$btnCreate.Location = New-Object System.Drawing.Point(800, 26)
$btnCreate.Size = New-Object System.Drawing.Size(126, 58)
$btnCreate.BackColor = [System.Drawing.Color]::FromArgb(215, 235, 215)
$grpCreate.Controls.AddRange(@($lblFirst, $txtFirst, $lblLast, $txtLast, $lblDisplay, $txtDisplay, $btnCreate))
$form.Controls.Add($grpCreate)
#endregion

#region Кнопки 2-4
$grpActions = New-Object System.Windows.Forms.GroupBox
$grpActions.Text = '3. Действия над существующим пользователем (пароль - поле в блоке 1)'
$grpActions.Location = New-Object System.Drawing.Point(12, 278)
$grpActions.Size = New-Object System.Drawing.Size(940, 150)

$btnDisable = New-Object System.Windows.Forms.Button
$btnDisable.Text = '2. Заблокировать пользователя (поиск по имени)'
$btnDisable.Location = New-Object System.Drawing.Point(16, 28)
$btnDisable.Size = New-Object System.Drawing.Size(290, 44)
$btnDisable.BackColor = [System.Drawing.Color]::FromArgb(235, 215, 215)

$btnEnable = New-Object System.Windows.Forms.Button
$btnEnable.Text = '3. Разблокировать пользователя (поиск по имени)'
$btnEnable.Location = New-Object System.Drawing.Point(316, 28)
$btnEnable.Size = New-Object System.Drawing.Size(290, 44)
$btnEnable.BackColor = [System.Drawing.Color]::FromArgb(215, 225, 235)

$btnDelete = New-Object System.Windows.Forms.Button
$btnDelete.Text = '4. Удалить пользователя (поиск по имени)'
$btnDelete.Location = New-Object System.Drawing.Point(616, 28)
$btnDelete.Size = New-Object System.Drawing.Size(290, 44)
$btnDelete.BackColor = [System.Drawing.Color]::FromArgb(235, 225, 215)

$btnSetPwd = New-Object System.Windows.Forms.Button
$btnSetPwd.Text = '6. Сменить пароль (поиск по имени)'
$btnSetPwd.Location = New-Object System.Drawing.Point(16, 82)
$btnSetPwd.Size = New-Object System.Drawing.Size(290, 44)
$btnSetPwd.BackColor = [System.Drawing.Color]::FromArgb(225, 235, 215)

$lblPwdHint = New-Object System.Windows.Forms.Label
$lblPwdHint.Text = 'Пароль берётся из поля в блоке 1.'
$lblPwdHint.Location = New-Object System.Drawing.Point(316, 92)
$lblPwdHint.Size = New-Object System.Drawing.Size(420, 24)

$chkConfirmDelete = New-Object System.Windows.Forms.CheckBox
$chkConfirmDelete.Text = 'Подтверждать удаление (иначе без вопроса)'
$chkConfirmDelete.Location = New-Object System.Drawing.Point(740, 92)
$chkConfirmDelete.Size = New-Object System.Drawing.Size(200, 24)
$chkConfirmDelete.Checked = $true

$grpActions.Controls.AddRange(@($btnDisable, $btnEnable, $btnDelete, $btnSetPwd, $lblPwdHint, $chkConfirmDelete))
$form.Controls.Add($grpActions)
#endregion

#region Кнопка 5: копирование прав
$grpCopy = New-Object System.Windows.Forms.GroupBox
$grpCopy.Text = '4. Копирование прав (членство в группах)'
$grpCopy.Location = New-Object System.Drawing.Point(12, 440)
$grpCopy.Size = New-Object System.Drawing.Size(940, 100)

$lblSrc = New-Object System.Windows.Forms.Label
$lblSrc.Text = 'От кого копировать (логин):'
$lblSrc.Location = New-Object System.Drawing.Point(16, 30)
$lblSrc.Size = New-Object System.Drawing.Size(220, 24)
$txtSrc = New-Object System.Windows.Forms.TextBox
$txtSrc.Location = New-Object System.Drawing.Point(240, 28)
$txtSrc.Size = New-Object System.Drawing.Size(220, 24)

$btnSearchSrc = New-Object System.Windows.Forms.Button
$btnSearchSrc.Text = "🔍"
$btnSearchSrc.Location = New-Object System.Drawing.Point(465, 26)
$btnSearchSrc.Size = New-Object System.Drawing.Size(30, 30)
$btnSearchSrc.Font = New-Object System.Drawing.Font('Segoe UI Symbol', 10)
$btnSearchSrc.BackColor = [System.Drawing.Color]::FromArgb(230, 240, 255)
$btnSearchSrc.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnSearchSrc.Cursor = [System.Windows.Forms.Cursors]::Hand
$btnSearchSrc.Add_Click({
    $term = $txtSrc.Text.Trim()
    if ([string]::IsNullOrWhiteSpace($term)) {
        Write-Log "Введите часть имени или логина для поиска."
        return
    }
    $results = Find-User $term
    if (-not $results) {
        Write-Log "Пользователи по запросу '$term' не найдены."
        return
    }
    if ($results -is [System.Array] -and $results.Count -gt 1) {
        $selectForm = New-Object System.Windows.Forms.Form
        $selectForm.Text = "Выбор пользователя (найдено: $($results.Count))"
        $selectForm.Size = New-Object System.Drawing.Size(500, 400)
        $selectForm.StartPosition = 'CenterParent'

        $listBox = New-Object System.Windows.Forms.ListBox
        $listBox.Dock = [System.Windows.Forms.DockStyle]::Fill
        $listBox.SelectionMode = [System.Windows.Forms.SelectionMode]::One
        foreach ($u in $results) {
            $listBox.Items.Add("$($u.SamAccountName) — $($u.Name)")
        }
        $selectForm.Controls.Add($listBox)

        $btnOk = New-Object System.Windows.Forms.Button
        $btnOk.Text = "Выбрать"
        $btnOk.Dock = [System.Windows.Forms.DockStyle]::Bottom
        $btnOk.Height = 35
        $btnOk.DialogResult = [System.Windows.Forms.DialogResult]::OK
        $selectForm.Controls.Add($btnOk)

        if ($selectForm.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
            $selected = $listBox.SelectedItem
            if ($selected) {
                $sam = $selected.Split(' — ')[0]
                $txtSrc.Text = $sam
                Write-Log "Выбран пользователь: $sam"
            }
        }
    } elseif ($results -isnot [System.Array]) {
        $txtSrc.Text = $results.SamAccountName
        Write-Log "Найден пользователь: $($results.SamAccountName)"
    }
})

$lblDst = New-Object System.Windows.Forms.Label
$lblDst.Text = 'Кому копировать (логин):'
$lblDst.Location = New-Object System.Drawing.Point(16, 62)
$lblDst.Size = New-Object System.Drawing.Size(220, 24)
$txtDst = New-Object System.Windows.Forms.TextBox
$txtDst.Location = New-Object System.Drawing.Point(240, 60)
$txtDst.Size = New-Object System.Drawing.Size(220, 24)

$btnSearchDst = New-Object System.Windows.Forms.Button
$btnSearchDst.Text = "🔍"
$btnSearchDst.Location = New-Object System.Drawing.Point(465, 58)
$btnSearchDst.Size = New-Object System.Drawing.Size(30, 30)
$btnSearchDst.Font = New-Object System.Drawing.Font('Segoe UI Symbol', 10)
$btnSearchDst.BackColor = [System.Drawing.Color]::FromArgb(230, 240, 255)
$btnSearchDst.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnSearchDst.Cursor = [System.Windows.Forms.Cursors]::Hand
$btnSearchDst.Add_Click({
    $term = $txtDst.Text.Trim()
    if ([string]::IsNullOrWhiteSpace($term)) {
        Write-Log "Введите часть имени или логина для поиска."
        return
    }
    $results = Find-User $term
    if (-not $results) {
        Write-Log "Пользователи по запросу '$term' не найдены."
        return
    }
    if ($results -is [System.Array] -and $results.Count -gt 1) {
        $selectForm = New-Object System.Windows.Forms.Form
        $selectForm.Text = "Выбор пользователя (найдено: $($results.Count))"
        $selectForm.Size = New-Object System.Drawing.Size(500, 400)
        $selectForm.StartPosition = 'CenterParent'

        $listBox = New-Object System.Windows.Forms.ListBox
        $listBox.Dock = [System.Windows.Forms.DockStyle]::Fill
        $listBox.SelectionMode = [System.Windows.Forms.SelectionMode]::One
        foreach ($u in $results) {
            $listBox.Items.Add("$($u.SamAccountName) — $($u.Name)")
        }
        $selectForm.Controls.Add($listBox)

        $btnOk = New-Object System.Windows.Forms.Button
        $btnOk.Text = "Выбрать"
        $btnOk.Dock = [System.Windows.Forms.DockStyle]::Bottom
        $btnOk.Height = 35
        $btnOk.DialogResult = [System.Windows.Forms.DialogResult]::OK
        $selectForm.Controls.Add($btnOk)

        if ($selectForm.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
            $selected = $listBox.SelectedItem
            if ($selected) {
                $sam = $selected.Split(' — ')[0]
                $txtDst.Text = $sam
                Write-Log "Выбран пользователь: $sam"
            }
        }
    } elseif ($results -isnot [System.Array]) {
        $txtDst.Text = $results.SamAccountName
        Write-Log "Найден пользователь: $($results.SamAccountName)"
    }
})

$btnCopy = New-Object System.Windows.Forms.Button
$btnCopy.Text = '5. Скопировать права (поиск по имени)'
$btnCopy.Location = New-Object System.Drawing.Point(520, 26)
$btnCopy.Size = New-Object System.Drawing.Size(160, 58)
$btnCopy.BackColor = [System.Drawing.Color]::FromArgb(215, 230, 240)

$chkCopyReplace = New-Object System.Windows.Forms.CheckBox
$chkCopyReplace.Text = 'Заменить текущие группы (иначе добавить к существующим)'
$chkCopyReplace.Location = New-Object System.Drawing.Point(690, 30)
$chkCopyReplace.Size = New-Object System.Drawing.Size(240, 40)

$grpCopy.Controls.AddRange(@($lblSrc, $txtSrc, $btnSearchSrc, $lblDst, $txtDst, $btnSearchDst, $btnCopy, $chkCopyReplace))
$form.Controls.Add($grpCopy)
#endregion

#region Лог
$lblLog = New-Object System.Windows.Forms.Label
$lblLog.Text = 'Журнал операций:'
$lblLog.Location = New-Object System.Drawing.Point(14, 552)
$lblLog.Size = New-Object System.Drawing.Size(200, 24)

$logBox = New-Object System.Windows.Forms.TextBox
$logBox.Location = New-Object System.Drawing.Point(12, 578)
$logBox.Size = New-Object System.Drawing.Size(940, 130)
$logBox.Multiline = $true
$logBox.ReadOnly = $true
$logBox.ScrollBars = 'Vertical'
$logBox.Font = New-Object System.Drawing.Font('Consolas', 9)
$form.Controls.AddRange(@($lblLog, $logBox))

$btnClearLog = New-Object System.Windows.Forms.Button
$btnClearLog.Text = 'Очистить журнал'
$btnClearLog.Location = New-Object System.Drawing.Point(840, 714)
$btnClearLog.Size = New-Object System.Drawing.Size(112, 30)
$form.Controls.Add($btnClearLog)
#endregion

#region Обработчики
$btnCreate.Add_Click({
    $sam = $txtSam.Text.Trim()
    $first = $txtFirst.Text.Trim()
    $last = $txtLast.Text.Trim()
    $display = $txtDisplay.Text.Trim()
    $ou = Resolve-OU $txtOuTarget.Text
    if (-not $sam -or -not $first) {
        Add-Type -AssemblyName System.Windows.Forms
        [System.Windows.Forms.MessageBox]::Show('Заполните логин и имя.', 'AD User GUI', 'OK', 'Warning') | Out-Null
        return
    }
    if (Find-User $sam) {
        Write-Log "Ошибка: пользователь '$sam' уже существует."
        return
    }
    try {
        $upn = "$sam@$((Get-ADDomain).DNSRoot)"
        if ($chkPwdDefault.Checked) {
            $pwd = [System.Web.Security.Membership]::GeneratePassword(16, 4)
            $sec = ConvertTo-SecureString $pwd -AsPlainText -Force
        } else {
            if ([string]::IsNullOrWhiteSpace($txtNewPwd.Text)) {
                Write-Log 'Ошибка: укажите пароль или включите случайный пароль.'
                return
            }
            $sec = ConvertTo-SecureString $txtNewPwd.Text -AsPlainText -Force
        }
        $params = @{
            SamAccountName  = $sam
            GivenName       = $first
            Surname         = $last
            Name            = if ($display) { $display } else { "$first $last" }
            DisplayName     = if ($display) { $display } else { "$first $last" }
            UserPrincipalName = $upn
            AccountPassword = $sec
            Enabled         = $true
            Path            = $ou
            ErrorAction     = 'Stop'
        }
        $u = New-ADUser @params
        Write-Log "Создан пользователь: $($u.DistinguishedName)"
        if ($chkPwdDefault.Checked) { Write-Log "СЛУЧАЙНЫЙ ПАРОЛЬ для $sam : $pwd" }
    } catch {
        Write-Log "Ошибка создания '$sam': $($_.Exception.Message)"
    }
})

$btnDisable.Add_Click({
    $term = $txtSam.Text.Trim()
    if ([string]::IsNullOrWhiteSpace($term)) {
        Write-Log "Ошибка: введите логин или часть имени для поиска."
        return
    }
    $results = Find-User $term
    if (-not $results) {
        Write-Log "Ошибка: пользователь '$term' не найден."
        return
    }
    if ($results -is [System.Array] -and $results.Count -gt 1) {
        Write-Log "Ошибка: найдено несколько совпадений. Уточните логин."
        return
    }
    $u = $results
    try {
        Disable-ADAccount -Identity $u -ErrorAction Stop
        Write-Log "Пользователь '$($u.SamAccountName)' заблокирован (отключён)."
    } catch {
        Write-Log "Ошибка блокировки '$($u.SamAccountName)': $($_.Exception.Message)"
    }
})

$btnEnable.Add_Click({
    $term = $txtSam.Text.Trim()
    if ([string]::IsNullOrWhiteSpace($term)) {
        Write-Log "Ошибка: введите логин или часть имени для поиска."
        return
    }
    $results = Find-User $term
    if (-not $results) {
        Write-Log "Ошибка: пользователь '$term' не найден."
        return
    }
    if ($results -is [System.Array] -and $results.Count -gt 1) {
        Write-Log "Ошибка: найдено несколько совпадений. Уточните логин."
        return
    }
    $u = $results
    try {
        Enable-ADAccount -Identity $u -ErrorAction Stop
        Write-Log "Пользователь '$($u.SamAccountName)' разблокирован (включён)."
    } catch {
        Write-Log "Ошибка разблокировки '$($u.SamAccountName)': $($_.Exception.Message)"
    }
})

$btnDelete.Add_Click({
    $term = $txtSam.Text.Trim()
    if ([string]::IsNullOrWhiteSpace($term)) {
        Write-Log "Ошибка: введите логин или часть имени для поиска."
        return
    }
    $results = Find-User $term
    if (-not $results) {
        Write-Log "Ошибка: пользователь '$term' не найден."
        return
    }
    if ($results -is [System.Array] -and $results.Count -gt 1) {
        Write-Log "Ошибка: найдено несколько совпадений. Уточните логин."
        return
    }
    $u = $results
    if ($chkConfirmDelete.Checked) {
        $q = [System.Windows.Forms.MessageBox]::Show(
            "Удалить пользователя '$($u.SamAccountName)' (`n$($u.DistinguishedName))`n`nДействие необратимо.", 'AD User GUI',
            'YesNo', 'Warning')
        if ($q -ne 'Yes') { Write-Log "Удаление '$($u.SamAccountName)' отменено."; return }
    }
    try {
        Remove-ADUser -Identity $u -Confirm:$false -ErrorAction Stop
        Write-Log "Пользователь '$($u.SamAccountName)' удалён."
    } catch {
        Write-Log "Ошибка удаления '$($u.SamAccountName)': $($_.Exception.Message)"
    }
})

$btnSetPwd.Add_Click({
    $term = $txtSam.Text.Trim()
    if ([string]::IsNullOrWhiteSpace($term)) {
        Write-Log "Ошибка: введите логин или часть имени для поиска."
        return
    }
    $results = Find-User $term
    if (-not $results) {
        Write-Log "Ошибка: пользователь '$term' не найден."
        return
    }
    if ($results -is [System.Array] -and $results.Count -gt 1) {
        Write-Log "Ошибка: найдено несколько совпадений. Уточните логин."
        return
    }
    $u = $results
    try {
        if ($chkPwdDefault.Checked) {
            $pwd = [System.Web.Security.Membership]::GeneratePassword(16, 4)
            $sec = ConvertTo-SecureString $pwd -AsPlainText -Force
        } else {
            if ([string]::IsNullOrWhiteSpace($txtNewPwd.Text)) {
                Write-Log "Ошибка: укажите пароль в поле или включите случайный пароль."
                return
            }
            $sec = ConvertTo-SecureString $txtNewPwd.Text -AsPlainText -Force
            $pwd = $txtNewPwd.Text
        }
        Set-ADAccountPassword -Identity $u -Reset -NewPassword $sec -ErrorAction Stop
        Write-Log "Пароль пользователя '$($u.SamAccountName)' изменён."
        if ($chkPwdDefault.Checked) { Write-Log "НОВЫЙ ПАРОЛЬ для $($u.SamAccountName) : $pwd" }
        try {
            Set-ADUser -Identity $u -ChangePasswordAtLogon $true -ErrorAction Stop
            Write-Log "Установлен флаг 'сменить пароль при следующем входе' для '$($u.SamAccountName)'."
        } catch {
            Write-Log "Пароль сменён, но флаг смены при входе не установлен: $($_.Exception.Message)"
        }
    } catch {
        Write-Log "Ошибка смены пароля '$($u.SamAccountName)': $($_.Exception.Message)"
    }
})

$btnCopy.Add_Click({
    $termSrc = $txtSrc.Text.Trim()
    $termDst = $txtDst.Text.Trim()
    if ([string]::IsNullOrWhiteSpace($termSrc) -or [string]::IsNullOrWhiteSpace($termDst)) {
        Write-Log "Ошибка: укажите логины обоих пользователей."
        return
    }
    $srcResults = Find-User $termSrc
    $dstResults = Find-User $termDst
    if (-not $srcResults) {
        Write-Log "Ошибка: исходный пользователь '$termSrc' не найден."
        return
    }
    if (-not $dstResults) {
        Write-Log "Ошибка: целевой пользователь '$termDst' не найден."
        return
    }
    if ($srcResults -is [System.Array] -and $srcResults.Count -gt 1) {
        Write-Log "Ошибка: найдено несколько исходных пользователей. Уточните логин."
        return
    }
    if ($dstResults -is [System.Array] -and $dstResults.Count -gt 1) {
        Write-Log "Ошибка: найдено несколько целевых пользователей. Уточните логин."
        return
    }
    $src = $srcResults
    $dst = $dstResults
    try {
        $groups = @($src.MemberOf | Where-Object { $_ -notlike 'CN=Domain Users,*' })
        if ($chkCopyReplace.Checked) {
            $current = @(Get-ADUser -Identity $dst -Properties MemberOf).MemberOf
            $toRemove = @($current | Where-Object { $_ -notin $groups -and $_ -notlike 'CN=Domain Users,*' })
            foreach ($g in $toRemove) {
                try { Remove-ADGroupMember -Identity $g -Members $dst -Confirm:$false -ErrorAction Stop }
                catch { Write-Log "Не удалось убрать из $g : $($_.Exception.Message)" }
            }
        }
        $added = 0
        foreach ($g in $groups) {
            if ($dst.MemberOf -contains $g) { continue }
            try {
                Add-ADGroupMember -Identity $g -Members $dst -ErrorAction Stop
                $added++
            } catch {
                Write-Log "Не удалось добавить в $g : $($_.Exception.Message)"
            }
        }
        Write-Log "Права скопированы: '$($src.SamAccountName)' -> '$($dst.SamAccountName)'. Добавлено групп: $added."
    } catch {
        Write-Log "Ошибка копирования прав: $($_.Exception.Message)"
    }
})

$btnClearLog.Add_Click({ $logBox.Clear() })

$form.Add_Shown({
    $form.Activate()
    try { Write-Log "Модуль ActiveDirectory загружен. Домен: $((Get-ADDomain).DNSRoot)" }
    catch { Write-Log 'Модуль загружен, но домен определить не удалось - проверьте сеть и права.' }
})
#endregion

[System.Windows.Forms.Application]::Run($form)