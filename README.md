# Coverlock · Music Wallpaper para macOS

Bloqueie o Mac com **Control + Command + Q** para ver a capa do álbum que está tocando. Álbuns do Apple Music com arte animada podem ocupar a tela inteira. Com uma capa estática, o Coverlock cria um fundo desfocado e posiciona a arte acima do player. O macOS continua responsável pela foto de usuário, pelo campo de senha e pelo Touch ID.

O app tem dois modos. No **player compacto**, você pode voltar, pausar, avançar e arrastar a barra de tempo. O player desaparece junto com o login e volta ao mover o mouse. Com **Show lyrics**, a capa e os controles ficam à esquerda e a letra sincronizada à direita. Clique em um verso para ir àquele ponto da música. Cada monitor recebe seu próprio layout.

## Requisitos

- Mac com **macOS 26 ou posterior** e ferramentas de desenvolvimento com o **SDK do macOS 26 ou posterior**. O projeto usa SwiftUI, AppKit e AVFoundation.
- **Música** ou **Spotify** para Mac. A arte animada, os favoritos e a seleção de saída AirPlay estão disponíveis na integração com o Música. Letras e arte de catálogo dependem de conexão e da disponibilidade para cada faixa.

A configuração testada foi um Mac com Apple Silicon, macOS 27.0.1, Swift 6.3.2 e SDK 26.5, com uma tela Retina e uma LG ultrawide. A integração com o bloqueio usa interfaces privadas do macOS e pode precisar de ajustes após uma atualização do sistema.

## Instalação a partir do código-fonte

1. Instale as ferramentas da Apple, caso ainda precise delas, com `xcode-select --install`. Confira a versão do SDK com `xcrun --sdk macosx --show-sdk-version`.
2. Clone este repositório e execute o instalador local.

   ```sh
   git clone https://github.com/PKrutaa/music-wallpaper-macos.git
   cd music-wallpaper-macos
   ./install.sh
   ```

   O instalador compila o código, copia o app para `/Applications/Coverlock.app`, registra a extensão **AlbumSaver** e abre o menu ♪. Uma instalação anterior do Coverlock nesse caminho será substituída.

3. Em **Ajustes do Sistema → Imagem de Fundo → Protetor de Tela**, escolha o modo personalizado e procure **Coverlock Album** ou **AlbumSaver**. Se você usa configurações diferentes por monitor ou Space, selecione o protetor nos que deseja usar. Mantenha sua imagem de mesa selecionada separadamente. O nome das opções varia conforme a versão do macOS. [Guia da Apple para protetores de tela](https://support.apple.com/pt-br/guide/mac-help/mchl4b68853d/mac)
4. Comece a tocar uma faixa no Música ou no Spotify. Quando o macOS pedir, permita que o Coverlock controle o reprodutor em **Privacidade e Segurança → Automação**.
5. No menu ♪, confira **Show on lock screen** e **Background → Album art overlay**. Pressione **Control + Command + Q**. Ative **Open at login** se quiser iniciar o Coverlock ao entrar na sua conta.

## Opções do menu ♪

| Opção | Quando usar |
| --- | --- |
| **Show lyrics** | Alterna entre o player compacto e a letra sincronizada. A busca de letras começa quando a opção é ativada. |
| **Background → Keep my wallpaper** | Usa o atalho de bloqueio normal do macOS e mantém os controles do Coverlock. Para trocar também o protetor usado por inatividade, escolha outro nos Ajustes do Sistema. |
| **Preview for 10 seconds** | Exibe uma prévia do player na mesa para conferir a faixa e os controles. |
| **Iniciar protetor com a capa** | Aciona o protetor selecionado nos Ajustes do Sistema. |
| **Show on lock screen** | Ativa ou desativa os controles do Coverlock durante o bloqueio. |

## Se a capa não aparecer

- **A prévia funciona, mas o bloqueio mostra outra imagem.** A prévia é desenhada pelo app. O fundo do bloqueio depende da extensão selecionada como protetor de tela. Confira a seleção para o monitor afetado e teste outra vez com uma faixa tocando.
- **O protetor não aparece na lista.** Abra a cópia do Coverlock em Aplicativos, execute os comandos abaixo e reabra os Ajustes do Sistema. O segundo comando deve listar a extensão registrada. Depois, selecione-a como protetor.

  ```sh
  pluginkit -a /Applications/Coverlock.app/Contents/PlugIns/AlbumSaver.appex
  pluginkit -m -i com.krabduke.coverlock.AlbumSaver
  ```

- **A letra aparece, mas falta a arte.** As fontes são independentes. Para uma faixa do Música, o Coverlock tenta a imagem local e depois procura a edição correspondente no catálogo da Apple. Enquanto a imagem carrega, o protetor usa um fundo suave.
- **O menu não reconhece a faixa.** Confira se o reprodutor está aberto, se há uma faixa carregada e se a permissão de Automação está habilitada para ele.

## Privacidade e funcionamento

O app lê os metadados e envia comandos de reprodução por Apple Events. As consultas de arte enviam faixa e artista à Apple. Quando as letras estão ativadas, o Coverlock envia título, artista, álbum e duração ao LRCLIB. O Spotify fornece a URL da sua própria capa. [Catálogo da Apple](https://developer.apple.com/library/archive/documentation/AudioVideo/Conceptual/iTuneSearchAPI/) · [LRCLIB](https://lrclib.net)

O app grava a capa e o estado de reprodução em `~/Library/Application Support/Coverlock/NativeArt/`. A extensão AlbumSaver roda em sandbox, lê esse diretório e pode acessar a rede para reproduzir arte animada. Os painéis de mídia aceitam cliques durante o bloqueio. A digitação da senha fica no campo nativo do macOS.

## Desenvolvimento

```sh
./build.sh
codesign --verify --deep --strict build/Coverlock.app
```

O bundle gerado em `build/Coverlock.app` contém o app e a extensão, assinados localmente. O pacote Swift não tem dependências externas. Use `./build.sh` para testar o conjunto completo. O comando `swift build` sozinho compila apenas o executável principal.

| Caminho | Responsabilidade |
| --- | --- |
| `Sources/Coverlock/` | Menu, integração com os reprodutores, controles, letras e coordenação das telas. |
| `AlbumSaver/` | Renderização da capa, do fundo desfocado e da animação no protetor de tela. |
| `Sources/Coverlock/CompactLayout.swift` | Geometria compartilhada pelo player e pelo protetor para reservar espaço para a capa. |

## Desinstalação

Escolha outro protetor nos Ajustes do Sistema, desmarque **Open at login**, selecione **Quit Coverlock** no menu ♪ e mova o Coverlock de Aplicativos para o Lixo. Para apagar também a arte armazenada, remova `~/Library/Application Support/Coverlock/`.

## Origem e licença

Este projeto deriva do **Coverlock** de **krabduke**, a partir da versão **v0.2.1**. O histórico original e a licença MIT acompanham o repositório. A integração de janelas usa a técnica documentada pelo projeto SkyLightWindow. [Coverlock original](https://github.com/krabduke/coverlock/tree/dd112c8b965c35a4d599f095b223b1d13ab52da0) · [SkyLightWindow](https://github.com/Lakr233/SkyLightWindow) · [Licença MIT](LICENSE)
