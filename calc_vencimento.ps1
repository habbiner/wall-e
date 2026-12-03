<#
.SYNOPSIS
    Calcula as datas de vencimento (ultimo e proximo boleto) numa troca de dia de vencimento.

.DESCRIPTION
    Regra de referencia da Com4:
      - Vencimentos 05/10/15 cobram o mes ANTERIOR (referencia = mes do vencimento - 1)
      - Vencimentos 20/25    cobram o mes VIGENTE  (referencia = mes do vencimento)

    Chamado pelo Espanso (/venc e /logvenc):
      powershell.exe -NoProfile -ExecutionPolicy Bypass -File calc_vencimento.ps1 `
          -Atual 25 -Novo 10 -UltimoGerado 25/10 -Modo cliente

    Modo "cliente": texto para enviar ao cliente.
    Modo "interno": registro para o SAP.
    Mensagens iniciadas com aviso (emoji) sao para o atendente (NAO enviar ao cliente).
    Validacoes: dia atual = dia novo; data invalida; dia do ultimo boleto diferente do dia atual.

    IMPORTANTE: este arquivo e 100% ASCII de proposito. Acentos, bullets e emojis sao
    escritos como \uXXXX / \UXXXXXXXX e convertidos pela funcao U() na hora da saida.
    Assim funciona no Windows PowerShell 5.1 com ou sem BOM, sem corromper o texto.
#>
param(
    [Parameter(Mandatory = $true)][ValidateSet(5, 10, 15, 20, 25)][int]$Atual,
    [Parameter(Mandatory = $true)][ValidateSet(5, 10, 15, 20, 25)][int]$Novo,
    [Parameter(Mandatory = $true)][string]$UltimoGerado,
    [Parameter(Mandatory = $true)][ValidateSet('cliente', 'interno')][string]$Modo
)

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8

function U([string]$s) {
    $s = [regex]::Replace($s, '\\U([0-9A-Fa-f]{8})', { param($m) [char]::ConvertFromUtf32([Convert]::ToInt32($m.Groups[1].Value, 16)) })
    $s = [regex]::Replace($s, '\\u([0-9A-Fa-f]{4})', { param($m) [string][char][Convert]::ToInt32($m.Groups[1].Value, 16) })
    return $s
}

$cultura = [System.Globalization.CultureInfo]::InvariantCulture
$mesesPt = @('janeiro', 'fevereiro', 'mar\u00e7o', 'abril', 'maio', 'junho',
             'julho', 'agosto', 'setembro', 'outubro', 'novembro', 'dezembro')
$diasMesAnterior = 5, 10, 15   # vencimentos que cobram o m\u00eas anterior

# --- 1. Validacoes -----------------------------------------------------------
if ($Atual -eq $Novo) {
    Write-Output (U "\u26a0\ufe0f [N\u00c3O ENVIAR AO CLIENTE] O dia atual e o novo s\u00e3o iguais (dia $Novo). N\u00e3o h\u00e1 altera\u00e7\u00e3o de vencimento a ser feita.")
    exit
}

# --- 2. Leitura da data do ultimo boleto (dd/mm ou dd/mm/aaaa) ---------------
$entrada   = $UltimoGerado.Trim()
$ultimoDue = $null

if ($entrada -match '^(\d{1,2})/(\d{1,2})/(\d{4})$') {
    $dia = [int]$Matches[1]; $mes = [int]$Matches[2]; $ano = [int]$Matches[3]
    try { $ultimoDue = [datetime]::new($ano, $mes, $dia) } catch { $ultimoDue = $null }
}
elseif ($entrada -match '^(\d{1,2})/(\d{1,2})$') {
    # Sem ano: usa o ano (anterior, atual ou seguinte) cuja data fica mais perto de hoje.
    $dia = [int]$Matches[1]; $mes = [int]$Matches[2]
    $hoje = (Get-Date).Date
    $melhor = $null
    foreach ($ano in ($hoje.Year - 1), $hoje.Year, ($hoje.Year + 1)) {
        try {
            $cand = [datetime]::new($ano, $mes, $dia)
            if ($null -eq $melhor -or [math]::Abs(($cand - $hoje).TotalDays) -lt [math]::Abs(($melhor - $hoje).TotalDays)) {
                $melhor = $cand
            }
        } catch { }
    }
    $ultimoDue = $melhor
}

if ($null -eq $ultimoDue) {
    Write-Output (U "\u26a0\ufe0f [N\u00c3O ENVIAR AO CLIENTE] Data inv\u00e1lida ('$entrada'). Use dd/mm ou dd/mm/aaaa e rode o atalho novamente.")
    exit
}

# --- 2.1 Conferencia: o ultimo boleto deve vencer no dia ATUAL informado ----
if ($ultimoDue.Day -ne $Atual) {
    Write-Output (U ("\u26a0\ufe0f [N\u00c3O ENVIAR AO CLIENTE] O \u00faltimo boleto informado vence no dia " + $ultimoDue.Day + ", mas o vencimento atual indicado foi dia $Atual. Confira no sistema e rode o atalho novamente."))
    exit
}

# --- 3. C\u00e1lculo das referencias e dos vencimentos ----------------------------
$deslocaAtual = if ($Atual -in $diasMesAnterior) { -1 } else { 0 }
$refUltimo    = $ultimoDue.AddMonths($deslocaAtual)
$refProximo   = $refUltimo.AddMonths(1)

$baseProximo  = if ($Novo -in $diasMesAnterior) { $refProximo.AddMonths(1) } else { $refProximo }
$proximoDue   = [datetime]::new($baseProximo.Year, $baseProximo.Month, $Novo)

$mesUltimo    = $mesesPt[$refUltimo.Month - 1]
$mesProximo   = $mesesPt[$refProximo.Month - 1]
$ultimoStr    = $ultimoDue.ToString('dd/MM', $cultura)
$proximoStr   = $proximoDue.ToString('dd/MM', $cultura)
$intervalo    = [int]($proximoDue - $ultimoDue).TotalDays

# --- 4. Sa\u00edda ----------------------------------------------------------------
if ($Modo -eq 'cliente') {

    if (($Atual -in $diasMesAnterior) -and ($Novo -in 20, 25)) {
        $regra = '\U0001f4c5 Voc\u00ea pagar\u00e1 2 boletos no mesmo m\u00eas: como o vencimento mudou para o m\u00eas vigente, voc\u00ea pagar\u00e1 o referente ao m\u00eas passado no in\u00edcio do m\u00eas e o deste m\u00eas no final.'
    }
    elseif (($Atual -in 20, 25) -and ($Novo -in $diasMesAnterior)) {
        $regra = "\U0001f4c5 Haver\u00e1 um intervalo maior entre vencimentos: o pr\u00f3ximo boleto ser\u00e1 referente ao m\u00eas anterior e s\u00f3 vencer\u00e1 no m\u00eas seguinte, gerando um intervalo de $intervalo dias entre o \u00faltimo e o pr\u00f3ximo boleto."
    }
    else {
        $regra = '\U0001f4c5 Apenas ajuste no dia: a refer\u00eancia do m\u00eas de cobran\u00e7a continuar\u00e1 a mesma, alterando apenas o dia exato do pagamento dentro do m\u00eas.'
    }

    Write-Output (U ("Compreendo a sua solicita\u00e7\u00e3o para alterar a data de vencimento para o dia $Novo.`n`n" +
        "Para alinharmos as expectativas, como as nossas datas possuem refer\u00eancias de cobran\u00e7a diferentes (m\u00eas anterior vs. m\u00eas vigente), essa mudan\u00e7a gerar\u00e1 o seguinte ajuste no seu faturamento:`n`n" +
        "$regra`n`n" +
        "O cen\u00e1rio da sua assinatura ficar\u00e1 assim:`n" +
        "\u2022 \u00daltimo boleto gerado: vencimento em $ultimoStr (referente ao m\u00eas de $mesUltimo).`n" +
        "\u2022 Pr\u00f3ximo boleto a faturar: vencimento em $proximoStr (referente ao m\u00eas de $mesProximo).`n`n" +
        "Voc\u00ea est\u00e1 de acordo com este ajuste para que eu possa encaminhar a solicita\u00e7\u00e3o de altera\u00e7\u00e3o ao nosso setor Financeiro?"))
}
else {
    Write-Output (U ("Altera\u00e7\u00e3o Data Vencimento`n`n" +
        "Cliente entrou em contato solicitando para alterar a data de vencimento de seus boletos do dia $Atual para todo dia $Novo.`n`n" +
        "Foram passadas as seguintes informa\u00e7\u00f5es ao cliente:`n" +
        "\u00daltimo boleto gerado: $ultimoStr - Referente ao m\u00eas de $mesUltimo`n" +
        "Pr\u00f3ximo boleto gerado: $proximoStr - Referente ao m\u00eas de $mesProximo`n`n" +
        "Por gentileza, verificar."))
}
