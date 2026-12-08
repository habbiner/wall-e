<#
.SYNOPSIS
    Calcula as datas de vencimento (ultimo e proximo boleto) numa troca de dia de vencimento.

.DESCRIPTION
    Regra de referencia da Com4 (BDC - Data de Vencimento):
      - Vencimentos 05/10/15 cobram o mes ANTERIOR (referencia = mes do vencimento - 1)
      - Vencimentos 20/25    cobram o mes VIGENTE  (referencia = mes do vencimento)

    Chamado pelo Espanso (/venc e /logvenc):
      powershell.exe -NoProfile -ExecutionPolicy Bypass -File calc_vencimento.ps1 `
          -Atual 25 -Novo 10 -UltimoGerado 25/10 -Modo cliente

    Modo "cliente": texto para enviar ao cliente.
    Modo "interno": registro padronizado para o SAP (Alteracao Data Vencimento - Modelo).
    Mensagens iniciadas com aviso (emoji) sao para o atendente (NAO enviar ao cliente).

    IMPORTANTE: este arquivo e 100% ASCII de proposito. Acentos, bullets e emojis sao
    escritos como \uXXXX / \UXXXXXXXX e convertidos pela funcao U() na hora da saida.
    Assim funciona no Windows PowerShell 5.1 com ou sem BOM, sem corromper o texto.
#>
param(
    [Parameter(Mandatory = $true)][ValidateSet(5, 10, 15, 20, 25)][int]$Atual,
    [Parameter(Mandatory = $true)][ValidateSet(5, 10, 15, 20, 25)][int]$Novo,
    [Parameter(Mandatory = $true)][AllowEmptyString()][string]$UltimoGerado,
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
$diasMesAnterior = 5, 10, 15
$atualFmt = $Atual.ToString('00')
$novoFmt  = $Novo.ToString('00')

# --- 1. Validacoes -----------------------------------------------------------
if ($Atual -eq $Novo) {
    Write-Output (U "\u26a0\ufe0f [N\u00c3O ENVIAR AO CLIENTE] O dia atual e o novo s\u00e3o iguais (dia $novoFmt). N\u00e3o h\u00e1 altera\u00e7\u00e3o de vencimento a ser feita.")
    exit
}

# --- 2. Leitura da data do ultimo boleto (dd/mm ou dd/mm/aaaa; aceita / ou -) -
$entrada   = $UltimoGerado.Trim()
$ultimoDue = $null

if ($entrada -match '^(\d{1,2})[/-](\d{1,2})[/-](\d{4})$') {
    $dia = [int]$Matches[1]; $mes = [int]$Matches[2]; $ano = [int]$Matches[3]
    try { $ultimoDue = [datetime]::new($ano, $mes, $dia) } catch { $ultimoDue = $null }
}
elseif ($entrada -match '^(\d{1,2})[/-](\d{1,2})$') {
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

# --- 2.1 Conferencia: o ultimo boleto deve vencer no dia ATUAL informado -----
if ($ultimoDue.Day -ne $Atual) {
    $diaInfFmt = $ultimoDue.Day.ToString('00')
    Write-Output (U "\u26a0\ufe0f [N\u00c3O ENVIAR AO CLIENTE] O \u00faltimo boleto informado vence no dia $diaInfFmt, mas o vencimento atual indicado foi dia $atualFmt. Confira no sistema e rode o atalho novamente.")
    exit
}

# --- 3. Calculo das referencias e dos vencimentos ----------------------------
$deslocaAtual = if ($Atual -in $diasMesAnterior) { -1 } else { 0 }
$refUltimo    = $ultimoDue.AddMonths($deslocaAtual)
$refProximo   = $refUltimo.AddMonths(1)

$baseProximo  = if ($Novo -in $diasMesAnterior) { $refProximo.AddMonths(1) } else { $refProximo }
$proximoDue   = [datetime]::new($baseProximo.Year, $baseProximo.Month, $Novo)

$mesUltimo    = $mesesPt[$refUltimo.Month - 1]
$mesProximo   = $mesesPt[$refProximo.Month - 1]
$mesUltimoCap = $mesUltimo.Substring(0, 1).ToUpper() + $mesUltimo.Substring(1)
$mesProximoCap = $mesProximo.Substring(0, 1).ToUpper() + $mesProximo.Substring(1)

$fmtData      = if ($ultimoDue.Year -ne $proximoDue.Year) { 'dd/MM/yyyy' } else { 'dd/MM' }
$ultimoStr    = $ultimoDue.ToString($fmtData, $cultura)
$proximoStr   = $proximoDue.ToString($fmtData, $cultura)
$intervalo    = [int]($proximoDue - $ultimoDue).TotalDays

# --- 4. Saida ----------------------------------------------------------------
if ($Modo -eq 'cliente') {

    if (($Atual -in $diasMesAnterior) -and ($Novo -in 20, 25)) {
        $regra = '\U0001f4c5 Dois boletos no mesmo m\u00eas: como o novo vencimento passa a cobrar o m\u00eas vigente, voc\u00ea pagar\u00e1 o referente ao m\u00eas anterior no in\u00edcio do m\u00eas e o do m\u00eas atual no final.'
    }
    elseif (($Atual -in 20, 25) -and ($Novo -in $diasMesAnterior)) {
        $regra = "\U0001f4c5 Intervalo maior entre vencimentos: o pr\u00f3ximo boleto ser\u00e1 referente ao m\u00eas anterior e s\u00f3 vencer\u00e1 no m\u00eas seguinte, gerando um intervalo de $intervalo dias entre um boleto e outro."
    }
    else {
        $regra = '\U0001f4c5 Apenas ajuste no dia: a refer\u00eancia do m\u00eas de cobran\u00e7a continua a mesma, mudando apenas o dia do pagamento dentro do m\u00eas.'
    }

    Write-Output (U ("Certo! Sobre a altera\u00e7\u00e3o do seu vencimento para todo dia $novoFmt:`n`n" +
        "Como as nossas datas de vencimento possuem refer\u00eancias diferentes (dias 05, 10 e 15 cobram o m\u00eas anterior; dias 20 e 25 cobram o m\u00eas vigente), essa mudan\u00e7a gera o seguinte ajuste:`n`n" +
        "$regra`n`n" +
        "Na pr\u00e1tica, o seu faturamento ficar\u00e1 assim:`n" +
        "\u2022 \u00daltimo boleto gerado: vencimento em $ultimoStr (referente ao m\u00eas de $mesUltimo).`n" +
        "\u2022 Pr\u00f3ximo boleto: vencimento em $proximoStr (referente ao m\u00eas de $mesProximo).`n`n" +
        "Voc\u00ea concorda com esse ajuste? Se sim, j\u00e1 encaminho a solicita\u00e7\u00e3o ao nosso setor Financeiro."))
}
else {
    Write-Output (U ("Altera\u00e7\u00e3o Data Vencimento`n`n" +
        "Cliente entrou em contato solicitando para alterar a data de vencimento de seus boletos do dia $atualFmt para todo dia $novoFmt.`n`n" +
        "Foram passadas as seguintes informa\u00e7\u00f5es ao cliente:`n" +
        "\u2013 \u00daltimo boleto gerado: $ultimoStr \u2013 Referente ao m\u00eas de $mesUltimoCap`n" +
        "\u2013 Pr\u00f3ximo boleto gerado: $proximoStr \u2013 Referente ao m\u00eas de $mesProximoCap`n`n" +
        "Por gentileza, verificar."))
}
