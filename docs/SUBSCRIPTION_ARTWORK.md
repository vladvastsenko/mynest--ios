# MyNest subscription artwork (Debug only)

The normal build always uses a service name and simple colored initials, as Android Release does. In Debug only, 26 marks and 28 matching labels mirror Android QA artwork exactly. Labels outside the allowlist still display initials. Do not copy this table into a Release asset catalog or enable the Debug artwork build for a distributed binary without checking applicable mark usage terms. The marks identify services, not affiliation or endorsement.

Provenance: [Android source 72414bac](https://github.com/vladvastsenko/mynest/tree/72414bac2015b8c8240a01ee4655567a4872fbe5/app/src/debug/res/drawable) and [the Android artwork notes](https://github.com/vladvastsenko/mynest/blob/72414bac2015b8c8240a01ee4655567a4872fbe5/docs/subscription-brand-assets.md). Android pins Simple Icons at `e435c5fbddb13e490f4746281cda378a3c9e7001`. No new mark sources are added and no runtime network requests are used. Each Android VectorDrawable path, viewport, fill color and fill rule was converted to equivalent SVG coordinates and rasterized with librsvg/Cairo to 64 × 64 RGBA PNG; the resulting bytes live inside a Swift `#if DEBUG` block, not in application resources. The view call and its tests are also conditionally compiled.

| Source Android drawable stem | Android XML SHA-256 | iOS PNG SHA-256 |
| --- | --- | --- |
| sub_brand_applearcade | `19e3874e29b1b43f5d7da0b6fa54692f1bdd5c84c36900c1745d8025adac57fd` | `266200dfc2fde05d6c0db2f124f7c2e73a4b851e86a2fa29ebe81e61d0599639` |
| sub_brand_applemusic | `46b11ea024fb1bfbda4f94c31bcffde57b1e413de936df463554c3a5f72686fe` | `1c2163deff5f028a3f50c41c77cd6d75bf0ad91ab0d5bd386e886cc605805950` |
| sub_brand_appletv | `98d1901788666a78e6e72fa4039501657c56d90de5384f563c1d5ae251ec8262` | `3a8424b896b18cad5d5b1fffd2db4911b19aec8158ce6506b5cad532763849cb` |
| sub_brand_audible | `68cd23b4299e00f00f28117b5d242c8e0d29500647832272bef258037998d62c` | `4a979de17d593a3d2afe0dba947204ece45cdc141eb85af424c2be7aa7f3da3e` |
| sub_brand_crunchyroll | `1e7a0e883d78f530a0eee5a6c57484b771c5837c23aba9124b7eac6b4b388631` | `d4067bbd47d44bb30a4b4fedcfcf7983b7dabf235a3d3acdce55ebb0fdf1ea57` |
| sub_brand_deezer | `12f910fe52828e4a4ddc52ab791be43467f570a6c4d38bb11afc9b76c63c58d0` | `4390820041032fad861dff5e280a7fdc9d47aeee57f669e0c679910b7ec73b60` |
| sub_brand_discord | `4120e608c09cc24d0f15051a611ea3f5006fbf72e7094c958677b587e02dca52` | `a214b0982a1c4eaf51786c0604fd3798765e9afef616ca62425bd60a277e09dd` |
| sub_brand_dropbox | `93618c8305db8ef2388a3c3e499d2d01f7fcc94ebad2da2dff2c0a34f7640178` | `b0524035266f8271db44ee8b808fc7f879473a48d9921121903a1fd5fa9e8f81` |
| sub_brand_duolingo | `bdd8bad463107946e26bc259d17fa8011db2d87f31ff0762ac9a62d43c2becd7` | `0491a032fa90590d03e9f7cebf011a954ad5fc9389801cb0a09a2693ea654a35` |
| sub_brand_fitbit | `c34af685fced7fd36cefac5965cac06337811ae4e5c3217da0bc742b618e45fd` | `23c1404534fdbe59b2b15713ee6da4cf9bbd3ae7ff06168b2542692f56b8a7bf` |
| sub_brand_google | `32ed1a595a8afb50cd1200e5bb9ebda4bc4a9ff7d4d2fc02b44a70e2a7826b9a` | `0e0100a82e5c110204b582f7860504dae12c729c72fdc1b2b8f20c0364750438` |
| sub_brand_hbo | `424a91c8ced502a221a2e675f5b37730625ceb3ae1bd3a69a5f0993643ed7018` | `17a6989edfb91d1a19b2b6b6ea2e7468bc72dac369fa4aa4c331875abb9c58ff` |
| sub_brand_icloud | `aece97387a9834a2712aad0e30b33dff4dfd80da05492ba3e32b09a02a3803ee` | `8e1d9804ba95fe15a788a13ffa1b7b0790007aaecb014573ec842d4aa18aac7d` |
| sub_brand_mubi | `77c49642c07b9edb77053619a48ac571a334d834733a642744eec29815cfe538` | `8fa748903e805a652f5002f814f948cf2d39c54145dd840eacc5d29f72a4ecd7` |
| sub_brand_netflix | `69232e98634d69f319de2b83d3856307da0bbe70681073cabe6687181017008a` | `480b57986118bc57681811c5ab69d3708f77e402feac22a39d7d817982eda0ba` |
| sub_brand_nordvpn | `8b9ba1188ee876e4fe3681291649acbe595b393ae02e0ffdbb6fe09d0389445c` | `4d901340d9a2f5180dcfbe195273a87b903059674b1a3f8d0587c9b5b29929d2` |
| sub_brand_notion | `f80e04a7997510c5d4c976f7338a9c754e04c5b309926f1be315e5ff625213cf` | `6b2c2d50b40fa0b9bbb791c6adffca35cde43e6bb713d24900accbbd18d3078b` |
| sub_brand_paramountplus | `805425d987fe9e2e447605fdd2d9352b8e9928e7dfc953129b8d93c562ce2bb1` | `b575b596a37e9150a129d76cbcab921b8a7446b3c8b6364409c7e6aef5544256` |
| sub_brand_playstation | `9e60711dc9eae5f0fc31b81e6fcb6848bca7d90b522bc912e841746f2643d4c9` | `f440f9c85d7eff902a0b39d692f1684f89b745f0d43afd479197cd3d397ded50` |
| sub_brand_soundcloud | `5958f2709c4b32f297cb3372b97cb1a2c6295e9eeb10e05a69c3e494aae2faa7` | `b2006a4ce7e9aab13f5e80d96a648fd3af05a9e4c44749833170418ad747099a` |
| sub_brand_spotify | `db7520a080f24bf755a1ccdfeb406f5f7fc56e549d6208b9484adb2d722f73bd` | `644b8642fec26baac4c2d9005687ac24b9f4ccdef90e65bc34abd1d4eef80705` |
| sub_brand_strava | `13c952e3ce8fbc78b0536c9b8e487ccabb7d34e61451d660fcd52f39d295fb6d` | `d5362cf5a2b9d1e1f42b978338df20f8a8d87143b96b6ca9ad33c62f4d7c7d1c` |
| sub_brand_surfshark | `aa478d92d8b11dc6cab7f52a74382025e3418ab7c956fcd71666d47c977afa9d` | `bc8dab17303c4145e0f971a178e5ef43ef646e830a19122a5a520e114140b7a9` |
| sub_brand_tidal | `be0a027f74ddb271428a9052ba0b586210700e1d11beca1eb4a90e71942e0332` | `b1e4fd7006c3c91f1d1c59618ec2e7e59264d653770214b89a6d4eecb06b2e58` |
| sub_brand_twitch | `66968f9eaf55e1bf1da22983c9bfffb5bdf99634da8d9bcd1d3cce3c2ddef05f` | `8f0f4cd6f818b938973bf2c5ae629bacd769fd3f84a70682cc77be47b9c291a8` |
| sub_brand_youtube | `3f914f42a0d3c160eecc6a2d0b3610804d2bbbbef3eecd2b8f4cc097ef70b63a` | `0fa71bc504e06114db55933659b32da0abe9a71397033d2cf7dabb7812875c96` |
