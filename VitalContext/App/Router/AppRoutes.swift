import Foundation

enum AuthorizedRouter: Routable {
    case ask
    case runs
    case runDetail(id: UUID)
    case setup
    case inspector          // .sheet
    case seedData           // .sheet, debug builds only
}

enum UnAuthorizedRouter: Routable {
    case login
    case register
}
