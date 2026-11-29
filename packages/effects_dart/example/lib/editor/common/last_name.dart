/// The last name of [path], a path of a file, of a folder or of an asset: what is after its last
/// slash, with the slashes a folder's path may end in left out.
String lastNameOf(String path) => path
    .split('/')
    .lastWhere((String name) => name.isNotEmpty, orElse: () => '');
