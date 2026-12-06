class PostInstallPackage {
  final String id;
  final String name;
  final String description;
  final String wingetId;
  final List<String> detectNames;
  final String category;
  final String? externalUrl;
  final String source;

  const PostInstallPackage({
    required this.id,
    required this.name,
    required this.description,
    required this.wingetId,
    this.detectNames = const [],
    this.category = 'Utilidades',
    this.externalUrl,
    this.source = 'winget',
  });
}

class DevelopmentRuntime {
  final String id;
  final String name;
  final String description;
  final String category;
  final List<RuntimeVariant> variants;
  final bool supportsDefault;

  const DevelopmentRuntime({
    required this.id,
    required this.name,
    required this.description,
    required this.category,
    required this.variants,
    this.supportsDefault = false,
  });
}

class RuntimeVariant {
  final String label;
  final String wingetId;

  const RuntimeVariant(this.label, this.wingetId);
}

class KmsProduct {
  final String id;
  final String name;
  final String key;

  const KmsProduct({required this.id, required this.name, required this.key});
}

KmsProduct? windowsKmsProductForEdition(String? editionId, int? build) {
  if (editionId == null || build == null) return null;
  final edition = editionId.toLowerCase();
  if (edition.startsWith('core') ||
      edition.contains('home') ||
      edition.endsWith('eval')) {
    return null;
  }

  final versioned = <String, KmsProduct>{
    '9600:professional': const KmsProduct(
      id: 'win81_pro',
      name: 'Windows 8.1 Pro',
      key: 'GCRJD-8NW9H-F2CDX-CCM8D-9D6T9',
    ),
    '9600:enterprise': const KmsProduct(
      id: 'win81_enterprise',
      name: 'Windows 8.1 Enterprise',
      key: 'MHF9N-XY6XB-WVXMC-BTDCT-MKKG7',
    ),
    '9200:professional': const KmsProduct(
      id: 'win8_pro',
      name: 'Windows 8 Pro',
      key: 'NG4HW-VH26C-733KW-K6F98-J8CK4',
    ),
    '9200:enterprise': const KmsProduct(
      id: 'win8_enterprise',
      name: 'Windows 8 Enterprise',
      key: '32JNW-9KQ84-P47T8-D8GGY-CWCK7',
    ),
    '26100:serverstandard': const KmsProduct(
      id: 'server2025_standard',
      name: 'Windows Server 2025 Standard',
      key: 'TVRH6-WHNXV-R9WG3-9XRFY-MY832',
    ),
    '26100:serverdatacenter': const KmsProduct(
      id: 'server2025_datacenter',
      name: 'Windows Server 2025 Datacenter',
      key: 'D764K-2NDRG-47T6Q-P8T8W-YP6DF',
    ),
    '20348:serverstandard': const KmsProduct(
      id: 'server2022_standard',
      name: 'Windows Server 2022 Standard',
      key: 'VDYBN-27WPP-V4HQT-9VMD4-VMK7H',
    ),
    '20348:serverdatacenter': const KmsProduct(
      id: 'server2022_datacenter',
      name: 'Windows Server 2022 Datacenter',
      key: 'WX4NM-KYWYW-QJJR4-XV3QB-6VM33',
    ),
    '17763:serverstandard': const KmsProduct(
      id: 'server2019_standard',
      name: 'Windows Server 2019 Standard',
      key: 'N69G4-B89J2-4G8F4-WWYCC-J464C',
    ),
    '17763:serverdatacenter': const KmsProduct(
      id: 'server2019_datacenter',
      name: 'Windows Server 2019 Datacenter',
      key: 'WMDGN-G9PQG-XVVXX-R3X43-63DFG',
    ),
  }['$build:$edition'];
  if (versioned != null) return versioned;
  if (build < 10240) return null;

  const modern = <String, KmsProduct>{
    'professional': KmsProduct(
      id: 'win10_11_pro',
      name: 'Windows 10/11 Pro',
      key: 'W269N-WFGWX-YVC9B-4J6C9-T83GX',
    ),
    'professionaln': KmsProduct(
      id: 'win10_11_pro_n',
      name: 'Windows 10/11 Pro N',
      key: 'MH37W-N47XK-V7XM9-C7227-GCQG9',
    ),
    'professionalworkstation': KmsProduct(
      id: 'win10_11_workstations',
      name: 'Windows 10/11 Pro for Workstations',
      key: 'NRG8B-VKK3Q-CXVCJ-9G2XF-6Q84J',
    ),
    'professionaleducation': KmsProduct(
      id: 'win10_11_pro_education',
      name: 'Windows 10/11 Pro Education',
      key: '6TP4R-GNPTD-KYYHQ-7B7DP-J447Y',
    ),
    'education': KmsProduct(
      id: 'win10_11_education',
      name: 'Windows 10/11 Education',
      key: 'NW6C2-QMPVW-D7KKK-3GKT6-VCFB2',
    ),
    'educationn': KmsProduct(
      id: 'win10_11_education_n',
      name: 'Windows 10/11 Education N',
      key: '2WH4N-8QGBV-H22JP-CT43Q-MDWWJ',
    ),
    'enterprise': KmsProduct(
      id: 'win10_11_enterprise',
      name: 'Windows 10/11 Enterprise',
      key: 'NPPR9-FWDCX-D2C8J-H872K-2YT43',
    ),
    'enterprisen': KmsProduct(
      id: 'win10_11_enterprise_n',
      name: 'Windows 10/11 Enterprise N',
      key: 'DPH2V-TTNVB-4X9Q3-TJR4H-KHJW4',
    ),
    'enterpriseg': KmsProduct(
      id: 'win10_11_enterprise_g',
      name: 'Windows 10/11 Enterprise G',
      key: 'YYVX9-NTFWV-6MDM3-9PT4T-4M68B',
    ),
    'enterprisegn': KmsProduct(
      id: 'win10_11_enterprise_gn',
      name: 'Windows 10/11 Enterprise G N',
      key: '44RPN-FTY23-9VTTB-MP9BX-T84FV',
    ),
  };
  return modern[edition];
}

class OfficeDeploymentOption {
  final String id;
  final String name;
  final String description;
  final String channel;
  final String productId;
  final String clientEdition;
  final KmsProduct kmsProduct;
  final List<String> languages;

  const OfficeDeploymentOption({
    required this.id,
    required this.name,
    required this.description,
    required this.channel,
    required this.productId,
    required this.clientEdition,
    required this.kmsProduct,
    required this.languages,
  });
}

class PostInstallConfig {
  final String kmsHost;
  final bool windowsKms;
  final bool officeKms;
  final bool kmsRenewalTask;
  final Set<String> packageIds;

  const PostInstallConfig({
    required this.kmsHost,
    required this.windowsKms,
    required this.officeKms,
    required this.kmsRenewalTask,
    required this.packageIds,
  });

  bool get enabled => windowsKms || officeKms || packageIds.isNotEmpty;
}

const List<KmsProduct> windowsKmsProducts = [
  KmsProduct(
    id: 'win10_11_pro',
    name: 'Windows 10/11 Pro',
    key: 'W269N-WFGWX-YVC9B-4J6C9-T83GX',
  ),
  KmsProduct(
    id: 'win10_11_enterprise',
    name: 'Windows 10/11 Enterprise',
    key: 'NPPR9-FWDCX-D2C8J-H872K-2YT43',
  ),
  KmsProduct(
    id: 'win10_11_education',
    name: 'Windows 10/11 Education',
    key: 'NW6C2-QMPVW-D7KKK-3GKT6-VCFB2',
  ),
  KmsProduct(
    id: 'win10_11_workstations',
    name: 'Windows 10/11 Pro Workstations',
    key: 'NRG8B-VKK3Q-CXVCJ-9G2XF-6Q84J',
  ),
  KmsProduct(
    id: 'win81_pro',
    name: 'Windows 8.1 Pro',
    key: 'GCRJD-8NW9H-F2CDX-CCM8D-9D6T9',
  ),
  KmsProduct(
    id: 'win81_enterprise',
    name: 'Windows 8.1 Enterprise',
    key: 'MHF9N-XY6XB-WVXMC-BTDCT-MKKG7',
  ),
  KmsProduct(
    id: 'win8_pro',
    name: 'Windows 8 Pro',
    key: 'NG4HW-VH26C-733KW-K6F98-J8CK4',
  ),
  KmsProduct(
    id: 'win8_enterprise',
    name: 'Windows 8 Enterprise',
    key: '32JNW-9KQ84-P47T8-D8GGY-CWCK7',
  ),
];

const List<KmsProduct> officeKmsProducts = [
  KmsProduct(
    id: 'office2024_proplus',
    name: 'Office LTSC Professional Plus 2024',
    key: 'XJ2XN-FW8RK-P4HMP-DKDBV-GCVGB',
  ),
  KmsProduct(
    id: 'office2021_proplus',
    name: 'Office LTSC Professional Plus 2021',
    key: 'FXYTK-NJJ8C-GB6DW-3DYQT-6F7TH',
  ),
  KmsProduct(
    id: 'office2019_proplus',
    name: 'Office Professional Plus 2019',
    key: 'NMMKJ-6RK4F-KMJVX-8D9MJ-6MWKP',
  ),
  KmsProduct(
    id: 'office2016_proplus',
    name: 'Office Professional Plus 2016',
    key: 'XQNVK-8JYDB-WJ9W3-YJ8YR-WFG99',
  ),
  KmsProduct(
    id: 'office2013_proplus',
    name: 'Office Professional Plus 2013',
    key: 'YC7DK-G2NP3-2QQC3-J6H88-GVGXT',
  ),
  KmsProduct(
    id: 'office2013_standard',
    name: 'Office Standard 2013',
    key: 'KBKQT-2NMXY-JJWGP-M62JB-92CD4',
  ),
];

final List<OfficeDeploymentOption> officeDeploymentOptions = [
  OfficeDeploymentOption(
    id: 'office2024_proplus',
    name: 'Office LTSC Pro Plus 2024',
    description: 'Click-to-Run de volumen con canal PerpetualVL2024',
    channel: 'PerpetualVL2024',
    productId: 'ProPlus2024Volume',
    clientEdition: '64',
    kmsProduct: officeKmsProducts[0],
    languages: ['es-es', 'en-us'],
  ),
  OfficeDeploymentOption(
    id: 'office2021_proplus',
    name: 'Office LTSC Pro Plus 2021',
    description: 'Click-to-Run de volumen con canal PerpetualVL2021',
    channel: 'PerpetualVL2021',
    productId: 'ProPlus2021Volume',
    clientEdition: '64',
    kmsProduct: officeKmsProducts[1],
    languages: ['es-es', 'en-us'],
  ),
  OfficeDeploymentOption(
    id: 'office2019_proplus',
    name: 'Office Pro Plus 2019',
    description: 'Click-to-Run de volumen con canal PerpetualVL2019',
    channel: 'PerpetualVL2019',
    productId: 'ProPlus2019Volume',
    clientEdition: '64',
    kmsProduct: officeKmsProducts[2],
    languages: ['es-es', 'en-us'],
  ),
];

const List<PostInstallPackage> defaultPostInstallPackages = [
  PostInstallPackage(
    id: 'vscode',
    name: 'VS Code',
    description: 'Editor',
    wingetId: 'Microsoft.VisualStudioCode',
    detectNames: ['Visual Studio Code'],
    category: 'Editores e IDE',
  ),
  PostInstallPackage(
    id: 'git',
    name: 'Git',
    description: 'Control de versiones',
    wingetId: 'Git.Git',
    category: 'Herramientas de desarrollo',
  ),
  PostInstallPackage(
    id: 'docker',
    name: 'Docker',
    description: 'Desktop',
    wingetId: 'Docker.DockerDesktop',
    detectNames: ['Docker Desktop'],
    category: 'Contenedores y virtualización',
  ),
  PostInstallPackage(
    id: 'terminal',
    name: 'Windows Terminal',
    description: 'Terminal moderno',
    wingetId: 'Microsoft.WindowsTerminal',
    detectNames: ['Terminal Windows', 'Windows Terminal'],
    category: 'Terminales y acceso remoto',
  ),
  PostInstallPackage(
    id: 'wsl',
    name: 'WSL',
    description: 'Subsistema Linux',
    wingetId: 'Microsoft.WSL',
    detectNames: ['Windows Subsystem for Linux', 'Subsistema de Windows'],
    category: 'Contenedores y virtualización',
  ),
  PostInstallPackage(
    id: 'ubuntu',
    name: 'Ubuntu',
    description: 'Distro WSL',
    wingetId: 'Canonical.Ubuntu',
    category: 'Contenedores y virtualización',
  ),
  PostInstallPackage(
    id: 'chrome',
    name: 'Chrome',
    description: 'Navegador',
    wingetId: 'Google.Chrome.EXE',
    detectNames: ['Google Chrome'],
    category: 'Navegadores',
  ),
  PostInstallPackage(
    id: 'firefox',
    name: 'Firefox',
    description: 'Navegador',
    wingetId: 'Mozilla.Firefox',
    detectNames: ['Mozilla Firefox'],
    category: 'Navegadores',
  ),
  PostInstallPackage(
    id: 'android_studio',
    name: 'Android Studio',
    description: 'IDE Android',
    wingetId: 'Google.AndroidStudio',
    category: 'Editores e IDE',
  ),
  PostInstallPackage(
    id: 'visual_studio',
    name: 'Visual Studio',
    description: 'IDE completo',
    wingetId: 'Microsoft.VisualStudio.Community',
    detectNames: ['Visual Studio Community'],
    category: 'Editores e IDE',
  ),
  PostInstallPackage(
    id: 'vs_build_tools',
    name: 'VS Build Tools',
    description: 'Compiladores C++',
    wingetId: 'Microsoft.VisualStudio.BuildTools',
    detectNames: ['Visual Studio Build Tools'],
    category: 'Herramientas de desarrollo',
  ),
  PostInstallPackage(
    id: 'intellij',
    name: 'IntelliJ IDEA',
    description: 'IDE para Java y Kotlin',
    wingetId: 'JetBrains.IntelliJIDEA',
    detectNames: ['IntelliJ IDEA'],
    category: 'Editores e IDE',
  ),
  PostInstallPackage(
    id: 'pycharm',
    name: 'PyCharm',
    description: 'IDE para Python y ciencia de datos',
    wingetId: 'JetBrains.PyCharm',
    detectNames: ['PyCharm'],
    category: 'Editores e IDE',
  ),
  PostInstallPackage(
    id: 'webstorm',
    name: 'WebStorm',
    description: 'IDE para JavaScript y TypeScript',
    wingetId: 'JetBrains.WebStorm',
    detectNames: ['WebStorm'],
    category: 'Editores e IDE',
  ),
  PostInstallPackage(
    id: 'openidea',
    name: 'OpenIDEA',
    description: 'IDE nativo en Rust · fuente externa',
    wingetId: '',
    detectNames: ['OpenIDEA'],
    category: 'Editores e IDE',
    externalUrl: 'https://openidea.sh',
  ),
  PostInstallPackage(
    id: 'heidisql',
    name: 'HeidiSQL',
    description: 'Cliente DB',
    wingetId: 'HeidiSQL.HeidiSQL',
    category: 'Clientes de datos y API',
  ),
  PostInstallPackage(
    id: 'bruno',
    name: 'Bruno',
    description: 'Cliente API',
    wingetId: 'Bruno.Bruno',
    category: 'Clientes de datos y API',
  ),
  PostInstallPackage(
    id: 'putty',
    name: 'PuTTY',
    description: 'SSH clasico',
    wingetId: 'PuTTY.PuTTY',
    category: 'Terminales y acceso remoto',
  ),
  PostInstallPackage(
    id: 'termius',
    name: 'Termius',
    description: 'SSH moderno',
    wingetId: 'Termius.Termius',
    category: 'Terminales y acceso remoto',
  ),
  PostInstallPackage(
    id: 'ollama',
    name: 'Ollama',
    description: 'Modelos locales',
    wingetId: 'Ollama.Ollama',
    category: 'IA local',
  ),
  PostInstallPackage(
    id: 'cuda',
    name: 'CUDA Toolkit',
    description: 'GPU compute',
    wingetId: 'Nvidia.CUDA',
    detectNames: ['NVIDIA CUDA Toolkit'],
    category: 'IA local',
  ),
  PostInstallPackage(
    id: 'nanazip',
    name: 'NanaZip',
    description: 'Compresor',
    wingetId: 'M2Team.NanaZip',
  ),
  PostInstallPackage(
    id: 'inno_setup',
    name: 'Inno Setup',
    description: 'Instaladores',
    wingetId: 'JRSoftware.InnoSetup',
  ),
  PostInstallPackage(
    id: 'bleachbit',
    name: 'BleachBit',
    description: 'Limpieza',
    wingetId: 'BleachBit.BleachBit',
  ),
  PostInstallPackage(
    id: 'dia',
    name: 'Dia',
    description: 'Diagramas',
    wingetId: 'gnome.Dia',
  ),
  PostInstallPackage(
    id: 'antigravity',
    name: 'Antigravity',
    description: 'IDE AI',
    wingetId: 'Google.Antigravity',
  ),
  PostInstallPackage(
    id: 'teams',
    name: 'Teams',
    description: 'Comunicacion',
    wingetId: 'Microsoft.Teams',
  ),
  PostInstallPackage(
    id: 'obs',
    name: 'OBS Studio',
    description: 'Grabacion',
    wingetId: 'XPFFH613W8V6LV',
    detectNames: ['OBS Studio'],
    source: 'msstore',
  ),
  PostInstallPackage(
    id: 'powerbi',
    name: 'Power BI',
    description: 'BI Desktop',
    wingetId: '9NTXR16HNW1T',
    detectNames: ['Power BI Desktop'],
    source: 'msstore',
  ),
  PostInstallPackage(
    id: 'directx',
    name: 'DirectX',
    description: 'Runtime juegos',
    wingetId: 'Microsoft.DirectX',
  ),
  PostInstallPackage(
    id: 'vcredist_x64',
    name: 'VC++ 2015-2022 x64',
    description: 'Runtime C++',
    wingetId: 'Microsoft.VCRedist.2015+.x64',
    detectNames: ['2015-2022 Redistributable (x64)'],
  ),
  PostInstallPackage(
    id: 'vcredist_x86',
    name: 'VC++ 2015-2022 x86',
    description: 'Runtime C++',
    wingetId: 'Microsoft.VCRedist.2015+.x86',
    detectNames: ['2015-2022 Redistributable (x86)'],
  ),
];

const List<DevelopmentRuntime> developmentRuntimes = [
  DevelopmentRuntime(
    id: 'php',
    name: 'PHP',
    description: 'Runtime para aplicaciones web y Composer',
    category: 'Lenguajes',
    supportsDefault: true,
    variants: [RuntimeVariant('PHP oficial', 'PHP.PHP')],
  ),
  DevelopmentRuntime(
    id: 'python',
    name: 'Python',
    description: 'Python, pip y Python Launcher',
    category: 'Lenguajes',
    supportsDefault: true,
    variants: [RuntimeVariant('Python oficial', 'Python.Python')],
  ),
  DevelopmentRuntime(
    id: 'java',
    name: 'Java · Temurin JDK',
    description: 'OpenJDK de Eclipse Adoptium',
    category: 'Lenguajes',
    supportsDefault: true,
    variants: [
      RuntimeVariant('Eclipse Temurin', 'EclipseAdoptium.Temurin.JDK'),
    ],
  ),
  DevelopmentRuntime(
    id: 'node',
    name: 'Node.js',
    description: 'Runtime JavaScript con npm',
    category: 'Lenguajes',
    supportsDefault: true,
    variants: [
      RuntimeVariant('Node.js mediante NVM', 'CoreyButler.NVMforWindows'),
    ],
  ),
  DevelopmentRuntime(
    id: 'dotnet',
    name: '.NET SDK',
    description: 'SDK para C#, F# y aplicaciones ASP.NET',
    category: 'Lenguajes',
    supportsDefault: true,
    variants: [RuntimeVariant('Microsoft .NET SDK', 'Microsoft.DotNet.SDK')],
  ),
  DevelopmentRuntime(
    id: 'go',
    name: 'Go',
    description: 'Toolchain oficial de Go',
    category: 'Lenguajes',
    supportsDefault: true,
    variants: [RuntimeVariant('Go oficial', 'GoLang.Go')],
  ),
  DevelopmentRuntime(
    id: 'rust',
    name: 'Rust',
    description: 'Rustup, Cargo y toolchain estable',
    category: 'Lenguajes',
    supportsDefault: true,
    variants: [RuntimeVariant('Rustup oficial', 'Rustlang.Rustup')],
  ),
  DevelopmentRuntime(
    id: 'ruby',
    name: 'Ruby',
    description: 'Ruby con MSYS2, RubyGems y Bundler',
    category: 'Lenguajes',
    supportsDefault: true,
    variants: [
      RuntimeVariant(
        'RubyInstaller con DevKit',
        'RubyInstallerTeam.RubyWithDevKit',
      ),
    ],
  ),
  DevelopmentRuntime(
    id: 'deno',
    name: 'Deno',
    description: 'Runtime seguro para JavaScript y TypeScript',
    category: 'Lenguajes',
    supportsDefault: true,
    variants: [RuntimeVariant('Deno oficial', 'DenoLand.Deno')],
  ),
  DevelopmentRuntime(
    id: 'bun',
    name: 'Bun',
    description: 'Runtime, bundler y gestor de paquetes JavaScript',
    category: 'Lenguajes',
    supportsDefault: true,
    variants: [RuntimeVariant('Bun oficial', 'Oven-sh.Bun')],
  ),
  DevelopmentRuntime(
    id: 'zig',
    name: 'Zig',
    description: 'Lenguaje y toolchain de sistemas multiplataforma',
    category: 'Lenguajes',
    supportsDefault: true,
    variants: [RuntimeVariant('Zig oficial', 'zig.zig')],
  ),
  DevelopmentRuntime(
    id: 'llvm',
    name: 'C/C++ · LLVM',
    description: 'Clang, LLVM y herramientas para C y C++',
    category: 'Lenguajes',
    supportsDefault: true,
    variants: [RuntimeVariant('LLVM oficial', 'LLVM.LLVM')],
  ),
  DevelopmentRuntime(
    id: 'powershell',
    name: 'PowerShell',
    description: 'Lenguaje de automatización y shell multiplataforma',
    category: 'Lenguajes',
    supportsDefault: true,
    variants: [RuntimeVariant('PowerShell oficial', 'Microsoft.PowerShell')],
  ),
  DevelopmentRuntime(
    id: 'mysql',
    name: 'MySQL Server',
    description: 'Servidor de base de datos MySQL',
    category: 'Bases de datos',
    supportsDefault: true,
    variants: [RuntimeVariant('MySQL Community', 'Oracle.MySQL')],
  ),
  DevelopmentRuntime(
    id: 'postgresql',
    name: 'PostgreSQL',
    description: 'Servidor de base de datos PostgreSQL',
    category: 'Bases de datos',
    supportsDefault: true,
    variants: [RuntimeVariant('PostgreSQL', 'PostgreSQL.PostgreSQL')],
  ),
  DevelopmentRuntime(
    id: 'mariadb',
    name: 'MariaDB Server',
    description: 'Servidor compatible con MySQL',
    category: 'Bases de datos',
    supportsDefault: true,
    variants: [RuntimeVariant('MariaDB', 'MariaDB.Server')],
  ),
];

PostInstallPackage? postInstallPackageById(String id) {
  for (final package in defaultPostInstallPackages) {
    if (package.id == id) return package;
  }
  return null;
}
