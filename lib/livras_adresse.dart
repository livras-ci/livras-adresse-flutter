/// Sélecteur d'adresse de livraison Livras pour les apps Flutter des partenaires.
///
/// L'app n'a que le jeton court de la session (`ast_…`), créé par son serveur.
/// La clé secrète reste sur le serveur, qui échange ensuite le code de traitement.
library;

export 'src/api.dart' show LivrasPickerApi, LivrasPickerException;
export 'src/models.dart'
    show
        LivrasAddressResult,
        LivrasConfirmation,
        LivrasEstimate,
        LivrasPartner,
        LivrasPickup,
        LivrasPlace,
        LivrasPosition,
        LivrasSessionInfo,
        LivrasSessionStatus;
export 'src/picker.dart' show LivrasAddressPicker, LivrasLocate;
